# Decision log

Significant technical decisions for this project: what we chose, what we rejected, and why. Add new entries at the top. When a decision is reversed or replaced, add a new entry and mark the old one **Superseded by D-NNN** instead of deleting it.

| ID | Date | Decision | Status |
|---|---|---|---|
| [D-014](#d-014-pin-github-actions-to-full-commit-shas) | 2026-12-24 | Pin GitHub Actions to full commit SHAs | Accepted |
| [D-013](#d-013-secretless-sonar-authentication-instead-of-a-stored-token) | 2026-12-24 | Secretless Sonar authentication instead of a stored token | Accepted |
| [D-012](#d-012-ci-based-sonar-analysis-instead-of-automatic-analysis) | 2026-12-24 | CI-based Sonar analysis instead of Automatic Analysis | Accepted |
| [D-011](#d-011-sonarqube-cloud-report-first-then-enforce) | 2026-12-24 | SonarQube Cloud, report first, then enforce | Accepted (token choice superseded by D-013) |
| [D-010](#d-010-separate-test-step-with-summary-and-reports) | 2026-12-24 | Separate test step with summary and reports in CI | Accepted |
| [D-009](#d-009-review-agent-before-every-commit) | 2026-12-24 | Review agent before every commit | Accepted |
| [D-008](#d-008-docker-layer-caching-in-ci) | 2026-12-23 | Docker layer caching in CI | Accepted |
| [D-007](#d-007-eclipse-temurin-base-images) | 2026-12-23 | `eclipse-temurin` base images | Accepted |
| [D-006](#d-006-on-demand-self-hosted-runner-on-ec2) | 2026-12-23 | On-demand self-hosted runner on EC2 | Accepted |
| [D-005](#d-005-pull-requests-never-run-on-self-hosted-runners) | 2026-12-23 | Pull requests never run on self-hosted runners | Accepted |
| [D-004](#d-004-publish-docker-images-only-from-main) | 2026-12-22 | Publish Docker images only from `main` | Accepted |
| [D-003](#d-003-drop-macos-from-the-build-matrix) | 2026-12-22 | Drop macOS from the build matrix | Accepted |
| [D-002](#d-002-protect-main-with-a-ruleset) | 2026-12-22 | Protect `main` with a ruleset | Accepted |
| [D-001](#d-001-no-pull-requests-from-forks) | 2026-12-22 | No pull requests from forks | Accepted |

---

## D-014: Pin GitHub Actions to full commit SHAs

**Date:** 2026-12-24 · **Status:** Accepted

**Context.** The first CI-based Sonar analysis (PR #9) failed the quality gate with security rating C: three High-severity issues, "Use full commit SHA hash for this dependency", on the Docker actions in the `docker` job (`docker/login-action@v4`, `docker/setup-buildx-action@v4`, `docker/build-push-action@v7`). Version tags like `@v4` can be moved by the action's owner. If an action were compromised, a moved tag would run new code in our pipeline, and the `docker` job holds the Docker Hub credentials. Sonar only flagged lines it counted as new in the PR, but every tag-referenced action had the same weakness.

**Decision.** Reference every action in `.github/workflows/ci.yml` by its full 40-character commit SHA, with the exact release in a trailing comment:
```yaml
uses: docker/login-action@8aa5831fb8d48d8f76594c7ddde61ae58019f550 # v4.8.0
```
Each SHA is the commit the previously used tag pointed to on 2026-12-24 (so behaviour didn't change), matched to the exact release tag on the same commit. For `actions/checkout` and `actions/setup-java`, the SHAs match those recorded in an earlier job log.

**Alternatives.**
- **Pin only the three flagged actions:** smallest change, but the next PR touching the others would hit the same rule, and the risk is the same for all of them.
- **Keep version tags:** automatic patch updates, but anyone who can move the tag controls what runs.

**Consequences.**
- What runs can't change without a commit to this repo.
- Updates are no longer automatic: bump the SHA and the comment together, from the action's release page. A follow-up option is Dependabot for the `github-actions` ecosystem, which opens PRs that update SHA pins and their comments.
- New actions must be added the same way (recorded in `CLAUDE.md`).

---

## D-013: Secretless Sonar authentication instead of a stored token

**Date:** 2026-12-24 · **Status:** Accepted · **Amends:** D-011 (token choice) · **Details:** [plans/sonar-analysis.md](plans/sonar-analysis.md)

**Context.** D-011 planned a long-lived project analysis token stored as the GitHub secret `SONAR_TOKEN`. During setup, the first token was exposed in a screenshot and had to be revoked. SonarQube Cloud also supports **secretless analysis**: the job gets a signed, short-lived OIDC identity token from GitHub, and SonarQube Cloud exchanges it for an ephemeral analysis token (about 30 minutes). SonarSource's docs confirm it works with the Maven scanner.

**Decision.**
- The `sonar` job gets `permissions: id-token: write` and runs `SonarSource/sonarqube-auth-action` before the Maven analysis. The action exports `SONAR_TOKEN` for the following steps. No GitHub secret exists.
- The action is **pinned to the v1.2.0 commit SHA**. SonarSource's own docs and template use `@v1` / `@v1.2`, which are moving branches, so a change upstream could otherwise alter what runs.
- The organization and project key are taken from the action's outputs and passed on the command line, so a wrong key in `pom.xml` can't break the analysis. The `pom.xml` values remain a fallback for local runs.
- The auth step uses `continue-on-error`: if it fails, analysis is skipped with a warning, consistent with report-only (phase 1 of D-011).
- Enabled in SonarQube Cloud under **Administration → Organization settings → Analysis**.

**Alternatives.** Keep the stored project token: long-established and works with every scanner, but it's a long-lived credential that can leak and needs revoking and rotating.

**Consequences.**
- No credential at rest.
- A new third-party action is in the pipeline (mitigated by SHA pinning; updating it means changing the SHA deliberately).
- The setting is organization-wide and can't be limited to branches or workflows, so any workflow in this repository can get a token for this project. That's the same exposure as a repository secret, minus the long-lived credential.
- Fork pull requests can't use it, which doesn't matter given D-001.
- Not yet verified on the self-hosted EC2 runner; check on the first `main` run with `USE_SELF_HOSTED=true`.

---

## D-012: CI-based Sonar analysis instead of Automatic Analysis

**Date:** 2026-12-24 · **Status:** Accepted

**Context.** SonarQube Cloud offers two ways to analyse a project: **Automatic Analysis**, where it reads the code from GitHub itself, and **CI-based analysis**, where our pipeline runs the scanner and sends the results. A project can use only one. If Automatic Analysis is on when CI submits results, SonarQube Cloud rejects them ("You are running CI analysis while Automatic Analysis is enabled") and the `sonar` job fails. The first scan after import ran as Automatic Analysis and reported "Code coverage is not available with Automatic analysis".

**Decision.** Use CI-based analysis (the `sonar` job, `mvn verify sonar:sonar`) and turn Automatic Analysis off in the project's **Administration → Analysis Method**.

| | Automatic Analysis | CI analysis (chosen) |
|---|---|---|
| Setup | None | Workflow job and a `SONAR_TOKEN` secret |
| Coverage | Not available | Reads the JaCoCo report from our tests |
| Java accuracy | Source only, without compiled classes or libraries; some rules less accurate | Uses compiled code and dependencies from the Maven build; fewer false positives |
| Pipeline integration | Runs separately from CI | Runs in our workflow; can fail the job when the quality gate fails (phase 3 of D-011) |
| Control | SonarQube Cloud decides how to scan | Same JDK, Maven and settings as the rest of CI, versioned in `pom.xml` |

**Alternatives.** Keep Automatic Analysis and drop the `sonar` job: zero maintenance, but no coverage, the coverage condition of the quality gate couldn't work, and there would be no way to block merges from CI.

**Consequences.** CI needs credentials to submit results (a `SONAR_TOKEN` secret at the time; replaced by secretless analysis in D-013). Analysis depends on our build succeeding. Coverage and the full quality gate become available.

---

## D-011: SonarQube Cloud, report first, then enforce

**Date:** 2026-12-24 · **Status:** Accepted · **Details:** [plans/sonar-analysis.md](plans/sonar-analysis.md)

**Context.** CI built and tested the code but measured neither code quality nor coverage, and nothing would stop a PR that added bugs, vulnerabilities or untested code.

**Decision.**
- **SonarQube Cloud** (hosted), free for public repositories, with pull request analysis and PR comments.
- A **separate `sonar` job**, not extra steps in `build`, so a Sonar outage or bad token can't fail the required `build` checks.
- The **Maven scanner** (`sonar-maven-plugin`, version pinned), with **JaCoCo** for coverage and `lombok.config` marking generated code so it doesn't count against coverage.
- A **project analysis token** stored as the repository secret `SONAR_TOKEN`. *Superseded by D-013: secretless analysis, no stored token.*
- **Quality gate "Sonar way", applied to new code only.**
- **Rollout:** phase 1 report-only, phase 2 tune, phase 3 make the `sonar` check required.

**Alternatives.**
- **Self-hosted SonarQube Community Build:** free licence, but a server to run and patch (~$30-60/month), and no pull request analysis in the free edition.
- **Generic `sonarqube-scan-action`:** works for any language, but doesn't know Maven's compiled classes and classpath without extra configuration.
- **Enforce the gate from day one:** strictest, but an untuned gate could block unrelated PRs.

**Consequences.** PRs take 2-3 minutes longer (in parallel with `build`). The free plan only covers public repositories; if the repository becomes private, SonarQube Cloud is a paid plan priced by lines of code.

---

## D-010: Separate test step with summary and reports

**Date:** 2026-12-24 · **Status:** Accepted

**Context.** Tests ran hidden inside `mvn package`, so a failing test looked like a build failure, and only a context-load test existed.

**Decision.** Add `@WebMvcTest` controller tests with mocked repositories. In the `build` job, run `mvn test` as its own step, write a per-suite results table to the job summary, upload the surefire reports as an artifact (also on failure), then package with `-DskipTests`.

**Alternatives.** A third-party test-report action: richer output, but another external dependency with access to the workflow.

**Consequences.** Failures point at the test step. Required check names didn't change.

---

## D-009: Review agent before every commit

**Date:** 2026-12-24 · **Status:** Accepted

**Context.** The repository is public. AWS account IDs and instance IDs had appeared in terminal output during the work, and it's easy for such values to end up in docs or config by accident.

**Decision.** Before any commit or push, changed files go through the `code-improver` review agent, checking for secrets and account-specific values as well as bugs. Recorded in `CLAUDE.md`.

**Consequences.** Slightly slower commits. Caught a corrupted script shebang that had been committed earlier.

---

## D-008: Docker layer caching in CI

**Date:** 2026-12-23 · **Status:** Accepted

**Context.** The `docker` job failed with HTTP 429 from Maven Central: the Dockerfile's `mvn dependency:go-offline` re-downloaded every dependency on each run, from GitHub's shared runner IPs.

**Decision.** Buildx with the GitHub Actions cache (`cache-from`/`cache-to: type=gha`), so the dependency layer is reused until `pom.xml` changes.

**Alternatives.** Build the JAR once in `build` and copy it into the image: removes Maven from the Docker build entirely, but changes how the Dockerfile works locally. At larger scale: an internal artifact proxy (Artifactory, Nexus or CodeArtifact).

**Consequences.** The first run after a `pom.xml` change still downloads everything.

---

## D-007: `eclipse-temurin` base images

**Date:** 2026-12-23 · **Status:** Accepted

**Context.** `openjdk:17-slim` was removed from Docker Hub and the image build broke.

**Decision.** `maven:3.9-eclipse-temurin-17` for the build stage and `eclipse-temurin:17-jre` for the runtime stage, with `groupadd`/`useradd` for the non-root user (Ubuntu-based image).

**Consequences.** Maintained images with Java 17 security updates. Verified locally: non-root user, Java 17, and `wget` present for the health check.

---

## D-006: On-demand self-hosted runner on EC2

**Date:** 2026-12-23 · **Status:** Accepted · **Details:** [self-hosted-runner-plan.md](self-hosted-runner-plan.md), [runbook](runbooks/self-hosted-runner.md)

**Context.** We wanted a self-hosted runner that only exists, and costs money, while in use.

**Decision.**
- A separate Terraform root module (`terraform/runner/`) with its own state, so destroying it can't affect the app stack.
- Default VPC, **security group with no inbound rules**: the runner long-polls GitHub over outbound HTTPS, and security groups are stateful.
- IAM role with SSM access only (shell access without SSH keys or port 22), IMDSv2 with hop limit 1, and power-off after 4 hours.
- Registration with a **1-hour registration token** requested by the operator's `gh` login. No personal access token stored in AWS.
- State in a new S3 bucket with S3 native locking (Terraform 1.10+), no DynamoDB table.
- The repo variable `USE_SELF_HOSTED` routes jobs to it, and falls back to GitHub-hosted runners when it's off.

**Alternatives.**
- **App VPC, private subnet:** needed only for private resources, and depends on the app stack and its NAT gateway.
- **PAT in SSM Parameter Store:** lets the runner start without a person, at the cost of a long-lived credential in AWS.
- **SSH instead of SSM:** needs port 22 and keys.

**Consequences.** About $0.04/hour while running. Startup needs an operator with `gh` and Terraform. The runner persists across jobs; at scale, runners should be ephemeral and autoscaled.

---

## D-005: Pull requests never run on self-hosted runners

**Date:** 2026-12-23 · **Status:** Accepted

**Context.** The repository is public. On a public repository, a pull request can run its own code on a self-hosted runner, with access to the machine and its IAM role.

**Decision.** The `runs-on` expressions send `pull_request` events to GitHub-hosted runners. Only pushes to `main` and manual runs can use the EC2 runner.

**Consequences.** PRs don't get self-hosted speed. If the repository becomes private, revisit this, replacing it with runner pools separated by trust level.

---

## D-004: Publish Docker images only from `main`

**Date:** 2026-12-22 · **Status:** Accepted

**Context.** The Docker build and push steps ran on every matrix OS (failing on Windows and macOS) and on pull requests, which would publish images from unmerged code.

**Decision.** A separate `docker` job on Ubuntu that runs only on pushes to `main`, after all builds pass. Images are tagged `latest` and the commit SHA, and Docker Hub credentials live in the GitHub `DEV` environment.

**Consequences.** CI publishes to Docker Hub, but ECS pulls from ECR, so merges don't deploy to ECS yet (known gap).

---

## D-003: Drop macOS from the build matrix

**Date:** 2026-12-22 · **Status:** Accepted

**Context.** GitHub-hosted macOS jobs failed with "not acquired by Runner… capacity constraints", blocking CI.

**Decision.** Build on Ubuntu and Windows only. The application ships as a Linux container, so a macOS build added wait time without useful coverage.

---

## D-002: Protect `main` with a ruleset

**Date:** 2026-12-22 · **Status:** Accepted

**Decision.** A GitHub ruleset on `main`: changes only through pull requests, no force pushes or deletion, and required checks `build (ubuntu-latest)` and `build (windows-latest)`. Zero required approvals, because a solo maintainer can't approve their own pull request.

**Consequences.** Renaming the `build` job or changing the matrix breaks merging until the ruleset is updated.

---

## D-001: No pull requests from forks

**Date:** 2026-12-22 · **Status:** Accepted

**Decision.** Pull requests from forks are not merged. All work comes from branches in this repository.

**Consequences.** CI doesn't need fork-specific workarounds (such as `pull_request_target`), and repository secrets are available to PR workflows from same-repository branches.
