# Author Book API

A Spring Boot REST API for managing authors and books, backed by MySQL and deployed as a container to AWS ECS Fargate. Infrastructure is managed with Terraform, and CI runs on GitHub Actions.

## Prerequisites

- Java 17 (Maven is included via the `./mvnw` wrapper)
- Docker
- AWS CLI, configured for your account (`aws sts get-caller-identity`)
- Terraform 1.10 or later
- On Windows, run the scripts in **Git Bash**

All commands below are run from the repository root.

## Local development

**1. Start MySQL with the schema and sample data**

```bash
./scripts/local-setup.sh
```

This runs MySQL 8 in a Docker container named `local-mysql` on port 3306, creates the `authordb` database and `dev_user` / `dev_password`, and loads `src/main/resources/db/schema.sql` and `data.sql`. Running it again recreates the container from scratch.

**2. Run the application**

```bash
./mvnw spring-boot:run -Dspring-boot.run.profiles=local
```

The API listens on port 8080. If that port is taken, add `-Dspring-boot.run.arguments=--server.port=8090`.

Hibernate does not create or change tables (`ddl-auto=none`). When you change an entity, update `src/main/resources/db/schema.sql` to match and re-run `local-setup.sh`.

## API

| Method | Path | Description |
|---|---|---|
| GET | `/api/v1/authors` | List authors |
| GET | `/api/v1/authors/{id}` | Get one author |
| POST | `/api/v1/authors` | Create an author |
| PUT | `/api/v1/authors/{id}` | Update an author |
| DELETE | `/api/v1/authors/{id}` | Delete an author |
| GET | `/api/v1/books` | List books (with their authors) |
| GET | `/api/v1/books/{id}` | Get one book |
| POST | `/api/v1/books` | Create a book |
| PUT | `/api/v1/books/{id}` | Update a book |
| DELETE | `/api/v1/books/{id}` | Delete a book |
| GET | `/actuator/health` | Health check, including the database connection |

```bash
curl localhost:8080/api/v1/authors
curl -X POST localhost:8080/api/v1/authors \
  -H 'Content-Type: application/json' \
  -d '{"firstName":"Toni","lastName":"Morrison","nationality":"American"}'
```

## Testing

```bash
./mvnw test                                           # all tests
./mvnw test -Dtest=DemoApplicationTests               # one class
./mvnw test -Dtest=DemoApplicationTests#contextLoads  # one method
./mvnw -B package                                     # build and test, as CI does
```

- `AuthorControllerTest` and `BookControllerTest` test each endpoint (success and 404 cases) with the repositories mocked, so they run in seconds and need no database.
- `DemoApplicationTests` starts the whole application on the `test` profile: an in-memory H2 database with tables generated from the entities, so no MySQL is needed.

`./mvnw verify` also writes a coverage report to `target/site/jacoco/index.html` (JaCoCo). Lombok-generated getters and setters are left out of coverage via `lombok.config`.

Build with **JDK 17**, as CI does. On JDK 23 and later, javac no longer runs Lombok automatically, so a clean compile fails with "cannot find symbol" errors on getters and setters. If your default JDK is newer, point `JAVA_HOME` at a JDK 17 for this project.

## CI/CD

The workflow in `.github/workflows/ci.yml` runs on pull requests to `main`, pushes to `main`, and manually from the Actions tab.

| Job | When | What |
|---|---|---|
| `build (ubuntu-latest)`, `build (windows-latest)` | Always | Runs the tests (`mvn -B test`), shows a results table in the run summary, uploads the test reports as an artifact, then packages the JAR. Ubuntu also submits the dependency graph for Dependabot alerts. |
| `sonar` | Always | Runs the tests with coverage and sends the results to SonarQube Cloud, which comments on pull requests with its quality gate result. Report-only for now: it doesn't block merges. Authenticates with secretless analysis (a short-lived token per run, no stored secret); skipped with a warning if that fails |
| `docker` | Pushes to `main`, after both builds pass | Builds the image and pushes it to Docker Hub as `<user>/springboot-restapi-on-aws-ecs-fargate:latest` and `:<commit sha>` |

- `main` is protected: changes go through a pull request, and both `build` checks must pass.
- Docker Hub credentials (`DOCKERHUB_USER`, `DOCKERHUB_TOKEN`) are secrets in the GitHub `DEV` environment.
- Linux jobs on `main` can run on an on-demand self-hosted runner on EC2. See the [runner runbook](docs/runbooks/self-hosted-runner.md).
- SonarQube Cloud setup (one time): import the repository at sonarcloud.io, turn off **Automatic Analysis** (project **Administration → Analysis Method**), and turn on **secretless analysis for GitHub Actions** (organization **Administration → Organization settings → Analysis**). No token or GitHub secret is needed: each run gets a short-lived token through GitHub's OIDC. The organization and project keys also come from SonarQube Cloud at run time; the values in `pom.xml` are only a fallback for local runs. Design and rollout: [docs/plans/sonar-analysis.md](docs/plans/sonar-analysis.md).

## AWS infrastructure

The application stack in `terraform/` creates:

- VPC with public and private subnets across two availability zones, and a NAT gateway
- ECR repository
- ECS Fargate cluster, service and task definition
- Application Load Balancer (HTTP on port 80)
- Security groups and a CloudWatch log group

The **RDS MySQL database is not managed by Terraform.** Create it in the AWS console and load `schema.sql` into it. Then put its host and database name in `terraform/environments/<env>/terraform.tfvars` (`db_host`, `db_name`), and its credentials in `terraform/environments/<env>/secrets.tfvars`, which is gitignored:

```hcl
db_username = "..."
db_password = "..."
```

### Deploying

```bash
# 1. Terraform state bucket and lock table (once per environment)
./scripts/setup-aws.sh dev

# 2. Infrastructure
./scripts/tf.sh dev init
./scripts/tf.sh dev plan
./scripts/tf.sh dev apply

# 3. Application image to ECR (ECS runs <ECR repo>:latest)
./scripts/docker-build-push.sh dev

# 4. Check the deployment and call the API
./scripts/troubleshooting-ecs.sh
./scripts/test-api.sh dev
```

Use `prod` instead of `dev` for production. Order matters: the database must exist before the application is deployed, and the infrastructure before the image is pushed.

### Operating

```bash
aws logs tail /ecs/author-books-api-dev --follow   # application logs
./scripts/troubleshooting-ecs.sh                    # ECS service and task status
./scripts/check-resources.sh dev us-west-2          # list deployed resources
./scripts/tf.sh dev destroy                         # remove the infrastructure (RDS is kept)
./scripts/verify-destruction.sh dev us-west-2       # confirm nothing is left
```

Destroy development resources when you're not using them; the NAT gateway and load balancer are charged by the hour.

## Known gaps

- **CI does not deploy to ECS.** CI publishes the image to Docker Hub, but the ECS task definition pulls from ECR, which is only updated by `scripts/docker-build-push.sh`.
- **Terraform state for the application stack:** the S3 buckets in `terraform/environments/*/backend.tfvars` are obsolete and need replacing before the next deployment. The self-hosted runner already uses a new bucket (`author-books-api-tfstate-<account-id>`).
- **Scripts not yet updated** for the current layout: `deploy.sh` and `update-db-config.sh` still expect a `spring-boot-api/` directory, `monitor-api.sh` calls a `tf.sh output` command that doesn't exist, and `generate-secrets.sh` overwrites `secrets.tfvars` with a random password and RDS settings this Terraform doesn't use.

## Further documentation

- [CLAUDE.md](CLAUDE.md): architecture notes and commands, also used by Claude Code
- [Decision log](docs/decisions.md): what we decided, the alternatives, and why
- [Self-hosted runner design](docs/self-hosted-runner-plan.md) and [runbook](docs/runbooks/self-hosted-runner.md)
- [Sonar analysis plan](docs/plans/sonar-analysis.md)

## License

This project is licensed under the MIT License - see the LICENSE file for details.
