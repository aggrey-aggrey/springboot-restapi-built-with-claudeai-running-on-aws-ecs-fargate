# On-Demand Self-Hosted GitHub Actions Runner on EC2

**Status:** Implemented, not yet deployed. See [First-time setup](#first-time-setup).

## Summary

A GitHub Actions self-hosted runner on a single EC2 instance, managed by Terraform. The runner is temporary:

- `./scripts/runner-up.sh` creates the instance, waits for it to register as a runner for this repository, and routes Linux CI jobs to it.
- `./scripts/runner-down.sh` routes CI back to GitHub-hosted runners, removes the runner from GitHub, and destroys the instance.

CI keeps working when the runner is off: jobs fall back to GitHub-hosted runners.

## Goals and non-goals

**Goals**

- Spin a runner up for a working session and tear it down afterwards, so it only costs money while in use.
- Keep the runner completely separate from the application infrastructure (VPC, ECS, ALB), so destroying one can never affect the other.
- Avoid storing long-lived GitHub credentials in AWS or in Terraform state.
- No inbound network access to the runner (no SSH, no open ports).

**Non-goals**

- Autoscaling or a pool of runners. One instance is enough for this repository.
- Running the Windows build on the self-hosted runner. It stays on GitHub-hosted runners.
- Starting the runner automatically when a job is queued. It is started and stopped with the scripts.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Network placement | Default VPC, public subnet in `<region>a`, no inbound rules | Independent of the application stack and adds no cost (no NAT gateway). The instance has a public IP but accepts no inbound traffic. |
| GitHub registration | Short-lived registration token requested by the operator's `gh` login | No long-lived GitHub credential is stored in AWS. |
| Terraform state | New S3 bucket `author-books-api-tfstate-<account-id>` with S3 native locking | The old state buckets are obsolete. Native locking (`use_lockfile`) removes the need for a DynamoDB table. |

## Layout

```
terraform/runner/
├── providers.tf          # Terraform >= 1.10, aws ~> 5.0, s3 backend with use_lockfile
├── variables.tf
├── main.tf               # AMI lookup, default VPC/subnet, security group, IAM role, EC2 instance
├── user-data.sh.tftpl    # installs Docker, Maven and the runner, registers with GitHub
├── outputs.tf
└── environments/
    └── dev/
        ├── terraform.tfvars
        └── backend.tfvars    # key and region; the bucket name is passed by the scripts
scripts/
├── setup-runner-backend.sh   # one-time: creates the state bucket
├── runner-common.sh          # shared checks and helpers (sourced by the two below)
├── runner-up.sh
└── runner-down.sh
```

The runner is a separate Terraform root module with its own state file. Destroying it can only delete runner resources; the application stack in `terraform/` is never touched.

## AWS resources

| Resource | Configuration | Reason |
|---|---|---|
| EC2 instance | Ubuntu 24.04 (latest Canonical AMI), `t3.medium`, 30 GB encrypted gp3 root volume, IMDSv2 required with hop limit 1 | Maven and Docker builds need about 4 GB of RAM. IMDSv2 with hop limit 1 stops job containers from reading the instance's credentials. |
| Security group | No inbound rules; all outbound allowed | The runner only makes outbound HTTPS connections to GitHub. |
| IAM role and instance profile | `AmazonSSMManagedInstanceCore` only | Shell access through SSM Session Manager, without SSH keys or port 22. Add permissions in `main.tf` only when a job needs to call AWS. |
| Lifetime limit | The instance powers itself off after `max_lifetime_hours` (default 4) | Limits cost if nobody runs `runner-down.sh`. It stops rather than terminates, so Terraform state stays accurate. |

## Instance bootstrap

On first boot, `user-data.sh.tftpl`:

1. Schedules the power-off for the lifetime limit.
2. Installs `git`, `jq` and Maven from Ubuntu, and Docker Engine with buildx from get.docker.com. GitHub-hosted runners ship Maven and Docker; a plain Ubuntu instance doesn't.
3. Creates a non-root `runner` user in the `docker` group.
4. Downloads the GitHub Actions runner (latest release, or the version in `runner_version`).
5. Registers with labels `self-hosted`, `linux`, `x64`, `ec2`, and starts it as a systemd service.

Java isn't preinstalled. The workflow's `actions/setup-java` step installs it per job, as on GitHub-hosted runners.

## GitHub registration

`runner-up.sh` requests a runner **registration token** from the GitHub API using the operator's `gh` login. These tokens expire after one hour and can only register runners. The script passes the token to Terraform as `TF_VAR_runner_token`, and the instance uses it once at boot.

`runner-down.sh` looks up the runner by name and deletes it through the GitHub API before destroying the instance.

As a result, no personal access token is stored in AWS. The only GitHub credential in Terraform state or user data is the registration token, which expires within an hour.

The operator's `gh` login needs these permissions on the repository:

| Permission | Used for |
|---|---|
| Administration: Read and write | Requesting registration tokens, listing and deleting runners |
| Variables: Read and write | Setting `USE_SELF_HOSTED` |
| Metadata: Read | Required for all tokens |

A standard `gh auth login` (OAuth, `repo` scope) already includes these.

**Alternative not chosen:** store a personal access token in SSM Parameter Store and let the instance request its own registration token. That would allow starting the runner without a local `gh` login (for example from a scheduled workflow), at the cost of keeping a long-lived credential in AWS.

## Workflow changes

The repository variable `USE_SELF_HOSTED` decides where Linux jobs run. In `.github/workflows/ci.yml`:

```yaml
# build job (matrix)
runs-on: ${{ (matrix.os == 'ubuntu-latest' && vars.USE_SELF_HOSTED == 'true' && github.event_name != 'pull_request') && fromJSON('["self-hosted","linux","ec2"]') || matrix.os }}

# docker job
runs-on: ${{ vars.USE_SELF_HOSTED == 'true' && fromJSON('["self-hosted","linux","ec2"]') || 'ubuntu-latest' }}
```

- Only the Ubuntu leg of the build matrix and the `docker` job can use the runner. Windows always uses `windows-latest`.
- Pull requests always use GitHub-hosted runners (see [Security](#security)).
- Check names stay `build (ubuntu-latest)` and `build (windows-latest)`, so the branch ruleset is unaffected.
- If the variable is unset or `false`, everything runs on GitHub-hosted runners, so CI never waits for a runner that doesn't exist.
- A `workflow_dispatch` trigger was added, so the runner can be tried from the Actions tab without merging a pull request.

`runner-up.sh` sets the variable to `true` only after the runner is online. `runner-down.sh` sets it to `false` before removing anything.

## Usage

### First-time setup

1. Install Terraform **1.10 or later** (needed for S3 native locking).
2. Make sure `aws` is configured (`aws sts get-caller-identity`) and `gh` is logged in as an account with the permissions above.
3. Create the state bucket:
   ```bash
   ./scripts/setup-runner-backend.sh
   ```
4. In GitHub, under Settings → Actions → General, set "Fork pull request workflows from outside collaborators" to **Require approval for all external contributors**.

### Each session

```bash
# Start: creates the instance and waits until the runner is online (about 3–5 minutes)
./scripts/runner-up.sh dev

# ... push to main, or run the workflow from the Actions tab ...

# Stop: switches CI back, removes the runner, destroys the instance
./scripts/runner-down.sh dev
```

Both scripts ask for confirmation before Terraform changes anything. Pass `-auto-approve` as a second argument to skip it.

If `runner-down.sh` can't remove the runner because a job is running, wait for the job to finish (or cancel it) and run the script again.

### Troubleshooting

- **Runner never comes online:** `runner-up.sh` prints a command that shows the instance's boot log. `USE_SELF_HOSTED` is left unchanged, so CI keeps working.
- **Shell on the instance:** `terraform output ssm_session_command` in `terraform/runner/` (requires the AWS Session Manager plugin).
- **Instance powered off by the lifetime limit:** run `runner-down.sh` to clean up, or `runner-up.sh` to replace it with a fresh one.

## Security

This repository is **public**. On a public repository, a pull request from a fork can run its own code on a self-hosted runner, even if the pull request is never merged. That code could read anything on the machine and use its IAM role.

Mitigations:

1. **Pull requests never run on the self-hosted runner.** The `runs-on` expressions send them to GitHub-hosted runners. Only pushes to `main` and manual runs use it.
2. **Fork workflows require approval** (First-time setup, step 4).
3. **Minimal IAM permissions.** The instance role has SSM access only.
4. **Short-lived instance.** The runner exists only while in use, and powers off after the lifetime limit.
5. **No inbound access.** No open ports; shell access only through SSM.

## Cost

| Item | Approximate cost |
|---|---|
| `t3.medium` (us-west-2, on demand) | about $0.04 per hour while running |
| 30 GB gp3 volume | about $0.0033 per hour while the instance exists, including when powered off |
| Network | No NAT gateway in the default VPC |
| State bucket | A few cents per month |

A two-hour session costs about $0.10.
