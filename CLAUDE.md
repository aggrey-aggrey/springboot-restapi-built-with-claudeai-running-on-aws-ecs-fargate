# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Spring Boot 3.3 / Java 17 REST API for authors and books (MySQL), deployed as a container to AWS ECS Fargate. Infrastructure is Terraform; CI is GitHub Actions.

## Commands

```bash
./mvnw -B package                                    # build + tests (what CI runs)
./mvnw test                                          # tests only
./mvnw test -Dtest=DemoApplicationTests              # one test class
./mvnw test -Dtest=DemoApplicationTests#contextLoads # one test method
./mvnw spring-boot:run -Dspring-boot.run.profiles=local   # run against local MySQL
docker build -t author-books-api .                   # multi-stage image (Maven build inside)
```

There is no linter or formatter configured.

`./scripts/local-setup.sh` starts the local MySQL container (`local-mysql`, database `authordb`) and loads the schema and sample data; run it before `spring-boot:run` with the `local` profile.

**Stale scripts:** `deploy.sh` and `update-db-config.sh` still assume a `spring-boot-api/` subdirectory, `monitor-api.sh` calls a nonexistent `tf.sh output`, and `generate-secrets.sh` overwrites `secrets.tfvars` with a random password. The app is at the repo root and `pom.xml` defines no Maven profiles.

## Application architecture

- Package `io.redcell.demo`, entry point `AuthorBooksApplication`. Controllers call Spring Data JPA repositories directly; there is no service layer. Endpoints are under `/api/v1/authors` and `/api/v1/books`.
- `Book` ↔ `Author` is a many-to-many owned by `Book` through the `book_authors` join table. Entities use Lombok `@Data`.
- **Schema is not managed by Hibernate** (`ddl-auto=none`). The MySQL schema lives in `src/main/resources/db/schema.sql` (seed data in `data.sql`). Spring does not run these files: `local-setup.sh` loads them locally, and RDS needs them applied by hand. Entity changes need a matching change in `schema.sql`.
- Spring profiles:
  - `local`: MySQL at `localhost:3306/authordb`, user `dev_user` / `dev_password`.
  - `dev`, `prod`: logging and connection-pool tuning only. In ECS the datasource comes from the `SPRING_DATASOURCE_URL/USERNAME/PASSWORD` environment variables set in the task definition, which override the property files.
  - `test` (`src/test/resources`): in-memory H2 with `ddl-auto=create-drop`, so tests don't need MySQL or `schema.sql`. Tests must use `@ActiveProfiles("test")`; the base `application.properties` points at MySQL placeholders and will fail without it.

## Infrastructure (Terraform)

Two independent root modules, each with `environments/<env>/terraform.tfvars` and `backend.tfvars`:

- `terraform/` — app stack: VPC, ECR, ECS cluster/service/task definition, ALB, security groups, log group. Driven by `scripts/tf.sh <dev|prod> <init|plan|apply|destroy>`, which also requires a gitignored `environments/<env>/secrets.tfvars`. RDS is created manually in AWS, not by Terraform; only its connection details are passed in as variables. The S3 state buckets referenced in this module's backend files are obsolete.
- `terraform/runner/` — on-demand self-hosted GitHub Actions runner on EC2 (default VPC, egress only, SSM access). Requires Terraform >= 1.10 (S3 native locking). Never run it directly; use `scripts/setup-runner-backend.sh` once, then `scripts/runner-up.sh` / `scripts/runner-down.sh`. Design: `docs/self-hosted-runner-plan.md`; operating steps and troubleshooting: `docs/runbooks/self-hosted-runner.md`.

## CI/CD (`.github/workflows/ci.yml`)

- `build` job: matrix on `ubuntu-latest` and `windows-latest`. Runs `mvn -B test`, writes a per-suite results table to the job summary, uploads `target/surefire-reports/` as the `test-reports-<os>` artifact (14 days, also on failure), then `mvn -B package -DskipTests`. Ubuntu also submits the Maven dependency graph (needs `contents: write`).
- Controller tests in `src/test/java/io/redcell/demo/controller/` are `@WebMvcTest` slices with mocked repositories. They need `@MockBean(JpaMetamodelMappingContext.class)` because `@EnableJpaAuditing` is on the application class.
- Build with JDK 17. On JDK 23+, javac doesn't run Lombok by default, so a clean compile fails ("cannot find symbol" on getters). Surefire's `argLine` is `@{argLine} -Dnet.bytebuddy.experimental=true`: `@{argLine}` keeps JaCoCo's agent, so never override `argLine` on the command line or coverage silently disappears.
- `sonar` job: separate from `build` so a Sonar outage can't fail the required checks. Runs `mvn -B verify sonar:sonar` (JaCoCo report at `target/site/jacoco/jacoco.xml`, Sonar settings in `pom.xml` properties), authenticates with secretless analysis (`SonarSource/sonarqube-auth-action`, pinned to a commit SHA, needs `id-token: write`) instead of a stored token, passes the organization and project key from that action's outputs, and skips with a warning if authentication fails. There is no `SONAR_TOKEN` secret; don't add one. Report-only (phase 1 of `docs/plans/sonar-analysis.md`): not a required check and doesn't gate `docker`. `lombok.config` marks Lombok code `@Generated` so it's excluded from coverage.
- `docker` job: runs only on pushes to `main`, after `build` passes. Uses the GitHub **`DEV` environment** secrets `DOCKERHUB_USER` and `DOCKERHUB_TOKEN`, and pushes to **Docker Hub** as `<user>/springboot-restapi-on-aws-ecs-fargate:{latest,<sha>}`.
- When repo variable `USE_SELF_HOSTED` is `true`, the Ubuntu build leg and `docker` job run on the EC2 runner (labels `self-hosted, linux, ec2`). Pull requests always use GitHub-hosted runners because the repo is public.
- `main` is protected by a ruleset: changes go through a pull request, and the required checks are `build (ubuntu-latest)` and `build (windows-latest)`. Renaming the job or changing the matrix breaks merging until the ruleset is updated. Pull requests from forks are not accepted.

- Every action in the workflow is pinned to a full 40-character commit SHA with the release in a comment (`uses: owner/action@<sha> # vX.Y.Z`), per D-014. Sonar reports tag references (`@v4`) as High-severity security issues. When adding or updating an action, use the commit of a release tag and update the comment with it.

**Registry mismatch:** the ECS task definition pulls `<ECR repo>:latest`, which is pushed manually by `scripts/docker-build-push.sh`. CI publishes to Docker Hub instead, so a merge to `main` does not deploy to ECS.

## Decisions

Record significant technical decisions in `docs/decisions.md`: a new entry at the top with context, decision, alternatives considered and consequences. Never delete an entry; mark it superseded by the new one. Detailed designs go in `docs/plans/<topic>.md` and are linked from the entry.

## Pull requests

Every pull request gets a description written with the `pr-description` skill (the user's skill in `~/.claude/skills/pr-description`; What / Why / Changes from `git diff main...HEAD`). After pushing a branch for a PR, always run it and give the user the description, along with the PR link. Use it as the body when creating the PR (`gh pr create --body ...` if `gh` is logged in); otherwise the user pastes it.

## Before committing

Always run the changed files through the `code-improver` review agent before committing and pushing. Ask it to check for secrets and account-specific values (tokens, keys, passwords, AWS account IDs, instance IDs) as well as bugs; the repo is public. Commit and push only after it reports the changes are safe, and tell the user what it found.
