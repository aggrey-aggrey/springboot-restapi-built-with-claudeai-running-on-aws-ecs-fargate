# Plan: Add SonarQube Cloud analysis to CI

## Status (2026-12-24): phase 1 implemented

Reviewed and approved. Steps 1-4 and 6 are implemented on branch `sonar-analysis`. Remaining: manual setup steps A-D in SonarQube Cloud and GitHub, then phases 2 and 3.

**Secretless analysis approved and implemented** (2026-12-24, decision D-013). It replaces setup step C: there is no `SONAR_TOKEN` secret.

**Changes from the original plan:**
1. **`actions/cache@v6`** instead of `@v4` (v6 is the current major version; tag verified).
2. **Missing-token guard in the `sonar` job:** if `SONAR_TOKEN` isn't set, the analysis step is skipped with a warning and the job passes, instead of failing on every PR until setup step C is done.

**Found while testing:**
- On JDK 17 (same as CI): clean `verify` passes all 17 tests; coverage is 100% for both controllers and 91% overall; Lombok-generated methods are excluded.
- On the local default JDK 25, a clean compile fails: since JDK 23, javac no longer runs annotation processors such as Lombok by default. This predates this change and doesn't affect CI. Possible fix (not in scope unless approved): declare Lombok under `annotationProcessorPaths` in `maven-compiler-plugin`.
- `sonar.organization` / `sonar.projectKey` are set to SonarQube Cloud's usual defaults for a GitHub import (`aggrey-aggrey` and `aggrey-aggrey_springboot-restapi-built-with-claudeai-running-on-aws-ecs-fargate`). Confirm after setup step A.

## Change: secretless analysis instead of `SONAR_TOKEN` (approved, implemented)

**Why.** The plan stores a long-lived project token as the GitHub secret `SONAR_TOKEN`. SonarQube Cloud also offers **secretless analysis**: GitHub Actions gets a signed, short-lived OIDC identity token for each run, and SonarQube Cloud exchanges it for an ephemeral analysis token (30 minutes by default). Nothing long-lived is stored. During setup, the first token was exposed in a screenshot, which is exactly the risk this removes.

**Verified from SonarSource's docs** ([secretless analysis](https://docs.sonarsource.com/sonarqube-cloud/analyzing-source-code/ci-based-analysis/secretless-analysis), [GitHub setup](https://docs.sonarsource.com/sonarqube-cloud/analyzing-source-code/ci-based-analysis/github-actions-for-sonarcloud/secretless-github.md)):
- **Works with the Maven scanner.** SonarSource's own example is `mvn -B verify ...sonar-maven-plugin:sonar` with `fetch-depth: 0`, the same as our job.
- The step `SonarSource/sonarqube-auth-action` requests the token and exports it as `SONAR_TOKEN` for later steps, so the Maven command doesn't change.
- The job needs `permissions: id-token: write` (plus `contents: read`).
- Enabled once by an organization admin: **Administration → Organization settings → Analysis → Enable secretless analysis for GitHub Actions**.
- After it works, remove the `SONAR_TOKEN` secret.

**Workflow change (`sonar` job):**
```yaml
permissions:
  contents: read
  id-token: write            # lets the job request a GitHub OIDC token
# job-level env SONAR_TOKEN removed
steps:
  # ... checkout (fetch-depth: 0), JDK 17, Sonar cache: unchanged
  - name: Get SonarQube Cloud token (OIDC)
    id: sonar-auth
    continue-on-error: true    # report-only: don't fail the job if secretless isn't enabled yet
    uses: SonarSource/sonarqube-auth-action@b372e2c2930aadfcc4f4399446da1e12772709ad  # v1.2.0
  - name: Tests, coverage and Sonar analysis
    if: steps.sonar-auth.outcome == 'success'
    env:
      SONAR_ORG: ${{ steps.sonar-auth.outputs.organization }}
      SONAR_PROJECT: ${{ steps.sonar-auth.outputs.project-key }}
    run: mvn -B verify sonar:sonar -Dsonar.organization="$SONAR_ORG" -Dsonar.projectKey="$SONAR_PROJECT" --file pom.xml
  - name: Sonar authentication unavailable
    if: steps.sonar-auth.outcome != 'success'
    run: echo "::warning::Couldn't get a SonarQube Cloud token. Check that secretless analysis is enabled for the organization."
```

**Organization and project key from the auth action.** The action also outputs the `organization` and `project-key` that SonarQube Cloud has bound to this repository. Passing them on the command line means a wrong key in `pom.xml` can't break the analysis. The `pom.xml` values stay as a fallback for running Sonar locally (command-line values take priority). The outputs go through `env:` rather than being written into the `run:` line directly, the standard guard against script injection.

**Checked against SonarQube Cloud's onboarding template (2026-12-24).** It uses the same auth action, `id-token: write` and `fetch-depth: 0`, and pins its other actions to commit SHAs. It references the auth action as `@v1.2`, which is a **branch** (currently at the v1.2.0 commit `b372e2c`), not a release tag, so it can move. That's another reason to pin the SHA. Not adopted from the template: a separate workflow file (our job stays in `ci.yml` with the shared runner routing), JDK 21 Zulu (we keep JDK 17 Temurin, matching the build), and a separate Maven cache step (`setup-java` with `cache: maven` does the same).

**Tradeoffs:**

| | Stored token (`SONAR_TOKEN` secret) | Secretless (proposed) |
|---|---|---|
| Credential at rest | Long-lived token; can leak and needs revoking and rotating | None. Each run gets a token that expires in about 30 minutes |
| Setup | Create token, add secret | Org toggle, plus `id-token: write` and one action step |
| Supply chain | Nothing extra | Adds a SonarSource action that mints the token. **Pinned to the v1.2.0 commit SHA**, not the moving `v1` branch SonarSource's docs use, so a change upstream can't alter what runs |
| Scope | Project token: this project only | **Org-wide setting; can't be restricted to branches or workflows.** Any workflow in this repo can get a token for this project. Same exposure as a repo secret, minus the long-lived credential |
| Fork pull requests | Secret withheld from forks | Not supported (GitHub withholds `id-token`). Doesn't matter: forks aren't accepted (D-001) |
| Self-hosted runner (`main` with `USE_SELF_HOSTED=true`) | Works | GitHub issues OIDC tokens to self-hosted runners too; SonarSource's docs don't exclude them. **Verify on the first `main` run with the EC2 runner** |
| Maturity | Long-established | Newer feature, so less community experience |

**Other steps:**
- ~~Revoke the exposed token~~: done 2026-12-24. Secretless analysis enabled and Automatic Analysis turned off in SonarQube Cloud, also 2026-12-24.
- Record the decision as **D-013** in `docs/decisions.md`; it amends D-011's token choice.
- Update README setup steps and CLAUDE.md: replace "add `SONAR_TOKEN` secret" with "enable secretless analysis".

**Recommendation:** adopt secretless analysis. It removes the only long-lived credential in the Sonar setup, needs no change to the Maven command, and the main extra risk (a new action) is handled by pinning it to a commit SHA.

## Context

CI now builds, runs 17 tests (controller `@WebMvcTest` slices plus a context-load test) and publishes a Docker image, but nothing measures code quality or test coverage, and nothing would stop a PR that adds bugs, vulnerabilities or untested code. Goal: static analysis and coverage on every PR and on `main`, shown on the PR, starting as **report-only** and later becoming a **required check**.

Decisions already made:
- **SonarQube Cloud** (formerly SonarCloud): free for public repos, includes pull request analysis and PR comments, no server to run.
- **Report first, block later.**

## Approach

### 1. Coverage: JaCoCo in `pom.xml`

Sonar doesn't measure coverage itself; it reads a JaCoCo XML report.

- Add `jacoco-maven-plugin` **0.8.16** with two executions: `prepare-agent` (attaches the coverage agent to the test JVM) and `report` bound to `verify` (writes `target/site/jacoco/jacoco.xml`, which Sonar reads by default).
- **argLine handling:** JaCoCo passes its agent through the `argLine` property. Our local workaround `-DargLine="-Dnet.bytebuddy.experimental=true"` (needed for local JDK 25) would overwrite it and silently drop coverage. Fix with the standard pattern:
  - an empty `<argLine/>` default in `<properties>`
  - surefire configured with `<argLine>@{argLine} -Dnet.bytebuddy.experimental=true</argLine>`
  - This keeps the JaCoCo agent, makes local JDK 25 runs work with no extra flags (the CLAUDE.md/README workaround can be removed), and is harmless on JDK 17.

### 2. Lombok-generated code: `lombok.config` (new, repo root)

`@Data` generates getters, setters, `equals` and `hashCode` that no test calls. Without this they count as uncovered and drag coverage down for reasons unrelated to real behaviour.

```
config.stopBubbling = true
lombok.addLombokGeneratedAnnotation = true
```

JaCoCo excludes methods annotated `@Generated`, so coverage reflects code someone wrote.

### 3. Sonar configuration in `pom.xml`

- Pin `org.sonarsource.scanner.maven:sonar-maven-plugin` **5.9.0.7382** in `<pluginManagement>`, so `mvn sonar:sonar` always uses a known version.
- Non-secret properties in `<properties>`: `sonar.host.url=https://sonarcloud.io`, `sonar.organization=<org key>`, `sonar.projectKey=<project key>`. Org and project keys come from SonarQube Cloud after import (setup step A).
- The **Maven scanner** is used rather than the generic `sonarqube-scan-action`: for Java it already knows source folders, compiled classes and the dependency classpath, which Sonar's Java analyzer needs for accurate results. No hand-written `sonar-project.properties`.

### 4. New `sonar` job in `.github/workflows/ci.yml`

```yaml
sonar:
  # Report-only for now: not a required check, doesn't gate docker
  runs-on: ${{ vars.USE_SELF_HOSTED == 'true' && github.event_name != 'pull_request' && fromJSON('["self-hosted","linux","ec2"]') || 'ubuntu-latest' }}
  permissions:
    contents: read
  steps:
    - uses: actions/checkout@v4
      with:
        fetch-depth: 0        # full history: blame data and accurate "new code"
    - uses: actions/setup-java@v4
      with: { java-version: "17", distribution: temurin, cache: maven }
    - name: Cache Sonar analyzers
      uses: actions/cache@v6
      with:
        path: ~/.sonar/cache
        key: ${{ runner.os }}-sonar
    - name: Tests, coverage and Sonar analysis
      if: ${{ env.SONAR_TOKEN != '' }}     # job-level env: SONAR_TOKEN: ${{ secrets.SONAR_TOKEN }}
      run: mvn -B verify sonar:sonar
    - name: Sonar token missing
      if: ${{ env.SONAR_TOKEN == '' }}
      run: echo "::warning::SONAR_TOKEN secret is not set, so Sonar analysis was skipped."
```

- Runs on PRs (pull request analysis plus PR comment) and on pushes to `main` (main-branch history and the "new code" baseline). Linux only; Windows adds nothing to static analysis.
- Same runner routing as `docker`: PRs always on GitHub-hosted runners, so the secret and code from PR branches never touch the EC2 runner. `main` uses the EC2 runner when `USE_SELF_HOSTED=true` (it already has outbound access to `sonarcloud.io`).
- `contents: read` only; PR comments come from the SonarQube Cloud GitHub App, not from `GITHUB_TOKEN`.

### 5. Gate rollout

| Phase | Gate behaviour | Change |
|---|---|---|
| **1. Report** (this PR) | Analysis and PR comment; merges never blocked | Steps 1-4 |
| **2. Tune** | Watch results on several PRs; fix or mark false positives; confirm the gate is meaningful | None, or exclusions if needed |
| **3. Enforce** | Failing gate blocks merge | Add `-Dsonar.qualitygate.wait=true` (job fails when the gate fails), add `sonar` to the ruleset's required checks, and to the local `main-ruleset.json` template (kept outside the repo) |

Gate: Sonar's default **"Sonar way"**, applied to **new code** only (new bugs, vulnerabilities and code smells, unreviewed security hotspots, coverage under 80%, duplication over 3%). New code definition: **"Previous version"**, so existing code isn't judged retroactively.

### 6. Docs

- README: CI/CD table row for `sonar`, a link to the SonarQube Cloud project, and removal of the JDK 25 `-DargLine` note (now in `pom.xml`).
- CLAUDE.md: CI section describes the `sonar` job and gate phase; testing note updated for the argLine change.

## Manual setup (you, in SonarQube Cloud and GitHub)

- **A.** Sign in at sonarcloud.io with GitHub, create an organization from your GitHub account, and import this repository. This installs the SonarQube Cloud GitHub App, which posts PR comments. Note the **organization key** and **project key**.
- **B.** In the project: **Administration → Analysis Method → turn off Automatic Analysis.** CI-based analysis fails if Automatic Analysis is still on.
- **C.** Create a **project analysis token** (scoped to this project, not a global user token) and add it as repository secret **`SONAR_TOKEN`**.
- **D.** Set the new code definition to **Previous version**.

## Tradeoffs considered

| Decision | Chosen | Alternative | Why |
|---|---|---|---|
| Where analysis runs | **Separate `sonar` job** | Extra steps in the Ubuntu leg of `build` | Separate job: a Sonar outage or bad token can't fail the required `build (ubuntu-latest)` check, which matters while report-only, and it gets its own check name for phase 3. Cost: compiles and tests a second time (~1-2 min extra, in parallel with `build`) |
| Scanner | **Maven plugin** | Generic `sonarqube-scan-action` | Maven knows binaries and classpath; no duplicated config |
| Analysis method | **CI-based** | SonarQube Cloud Automatic Analysis | Automatic Analysis can't import coverage, and Java analysis is limited without compiled classes |
| Coverage tool | **JaCoCo** | None | Sonar can't compute coverage; without a report the coverage condition is meaningless |
| Token scope | **Project analysis token, repo secret** | User token; `DEV` environment secret | Least privilege: can only submit analysis for this project. An environment would add approval friction on every PR. Any collaborator with write access could read it from a branch workflow; acceptable given its narrow scope, and no fork PRs are accepted |
| Gate scope | **New code only** | Whole codebase | Avoids blocking PRs for pre-existing issues; quality improves as code is touched |
| Enforcement timing | **Report, then enforce** | Enforce now | Avoids false positives blocking unrelated PRs before the gate is tuned |

**Known limits:**
- The free plan covers **public** repos only. If the repo goes private, SonarQube Cloud becomes a paid plan priced by lines of code.
- The scanner downloads analyzers from SonarQube Cloud at runtime, so analysis depends on that service being up. That's another reason to start report-only.
- PRs take about 2-3 minutes longer, running in parallel with `build`.

## Files

- `pom.xml`: JaCoCo plugin, surefire argLine, Sonar plugin in pluginManagement, Sonar properties
- `lombok.config`: new
- `.github/workflows/ci.yml`: new `sonar` job
- `README.md`, `CLAUDE.md`: docs
- Phase 3 only: the GitHub ruleset on `main`, and the local `main-ruleset.json` template (outside the repo)
- This plan: `docs/plans/sonar-analysis.md`

## Verification

1. **Locally:** `./mvnw verify` with no extra flags on JDK 25. All 17 tests pass, and `target/site/jacoco/jacoco.xml` exists with non-zero controller coverage and no Lombok getters/setters listed.
2. **Before commit:** review agent on all changed files (secrets and bugs), per CLAUDE.md. Org and project keys are public identifiers; the token only lives in GitHub secrets.
3. **On the PR:** the `sonar` job passes; SonarQube Cloud posts a PR comment with the gate result and coverage on new code; required checks are unchanged (`build (ubuntu-latest)`, `build (windows-latest)`).
4. **After merge:** the push to `main` creates the main-branch analysis; the project dashboard shows coverage and issues.
5. **Before phase 3:** open a throwaway PR with an obvious issue (e.g. untested new code) and confirm the gate reports **Failed**, so enforcement will actually catch problems.
