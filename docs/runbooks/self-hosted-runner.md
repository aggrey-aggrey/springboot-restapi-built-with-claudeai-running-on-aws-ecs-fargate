# Runbook: Self-Hosted GitHub Actions Runner

How to start, use, and stop the on-demand EC2 runner. For the design and the reasons behind it, see [../self-hosted-runner-plan.md](../self-hosted-runner-plan.md).

Run every command in **Git Bash** from the **repository root** (the folder that contains `pom.xml`), unless a step says otherwise. Paths like `./scripts/runner-up.sh` don't work from inside `scripts/` or `terraform/`.

## Quick reference

```bash
read -r GH_TOKEN && export GH_TOKEN   # then paste your GitHub token and press Enter
./scripts/runner-up.sh dev            # start (3–5 minutes)
./scripts/runner-down.sh dev          # stop and destroy
```

---

## 1. One-time setup

### 1.1 Install Terraform 1.10 or later

S3 native state locking needs Terraform 1.10+.

```bash
terraform version
```

To upgrade a manually installed Terraform (replace the folder with wherever your `terraform.exe` lives):

```bash
cd ~/OneDrive/Documents/software/terraform
curl -LO https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_windows_amd64.zip
unzip -o terraform_1.17.3_windows_amd64.zip terraform.exe && rm terraform_1.17.3_windows_amd64.zip
terraform version
cd -
```

Once a newer Terraform has written a state file, older versions can't read it. Don't downgrade afterwards.

### 1.2 Configure the AWS CLI

```bash
aws sts get-caller-identity
```

This must print the AWS account you want the runner in. If it errors, run `aws configure`.

### 1.3 Create the state bucket

```bash
./scripts/setup-runner-backend.sh
```

Creates `author-books-api-tfstate-<account-id>` (versioned, encrypted, private). Safe to re-run; it exits if the bucket already exists.

### 1.4 Create a GitHub token

Create a **fine-grained personal access token**: GitHub → Settings → Developer settings → Personal access tokens → **Fine-grained tokens** → Generate new token.

| Field | Value |
|---|---|
| Expiration | e.g. 7 or 30 days |
| Repository access | **Only select repositories** → this repository (the permission list appears only after you select it) |
| Administration | **Read and write** (create and remove runners) |
| Variables | **Read and write** (lets the scripts create and change the `USE_SELF_HOSTED` repo variable) |
| Actions | Read-only (optional, for reading CI logs) |
| Metadata | Read-only (set automatically) |
| Everything else | No access |

"Variables" is a permission on the token, not the variable itself. You don't create `USE_SELF_HOSTED` by hand; `runner-up.sh` creates it on first run.

GitHub shows the token only once. Copy it before leaving the page. If you lose it, delete it and generate a new one.

### 1.5 Protect against fork pull requests

The repository is public. In GitHub → Settings → Actions → General, set "Fork pull request workflows from outside collaborators" to **Require approval for all external contributors**.

---

## 2. Log in to GitHub (every new terminal)

The scripts use the GitHub CLI (`gh`). The simplest way to give it your token is an environment variable that lasts only for the current terminal window.

**Step 1.** Clear any old value, then start reading:

```bash
unset GH_TOKEN
read -r GH_TOKEN && export GH_TOKEN
```

**Step 2.** The cursor moves to an empty line with no prompt. **Paste your token there** (right-click → Paste, or Shift+Insert) and press **Enter**. Don't type anything else at this point: whatever you enter becomes the token.

**Step 3.** Check:

```bash
gh auth status
```

Expected: `Logged in to github.com account aggrey-aggrey (GH_TOKEN)`.

**Step 4.** Run `clear` so the token doesn't stay visible on screen.

How it works: `gh` checks the `GH_TOKEN` environment variable before any saved login. `export` passes the variable to the scripts and the `gh` commands they run. A new terminal window starts without it, so repeat this section each time.

### Alternative: save the login permanently

Save the token in a file, log in from it, and delete the file:

1. In Notepad, paste the token, then **File → Save As**, go to `C:\Users\<you>`, set **Save as type** to **All files (\*.\*)**, and name it `"gh-token.txt"` (with the quotes, so Notepad doesn't add a second `.txt`).
2. Run:
   ```bash
   gh auth login --with-token < ~/gh-token.txt && rm ~/gh-token.txt
   ```

`gh` then stores the token in Windows Credential Manager until you run `gh auth logout` or the token expires.

`gh auth login --web` also works, but it grants access to all your repositories with no expiry.

---

## 3. Start the runner

```bash
./scripts/runner-up.sh dev
```

What happens:

1. Checks that `terraform`, `aws` and `gh` are installed and logged in, and that the state bucket exists.
2. Requests a runner registration token from GitHub (valid for 1 hour).
3. Shows the Terraform plan and asks you to type `yes`. Add `-auto-approve` to skip this: `./scripts/runner-up.sh dev -auto-approve`.
4. Waits up to 10 minutes for the runner to show as online in GitHub (usually 3–5).
5. Sets the repo variable `USE_SELF_HOSTED=true`.

Success ends with `Runner author-books-api-gh-runner-dev is online.`

## 4. Use the runner

While `USE_SELF_HOSTED` is `true`, the Ubuntu build and the `docker` job run on the EC2 runner for:

- pushes to `main` (merging a pull request), and
- manual runs: Actions tab → **Java CI with Maven** → **Run workflow**.

Pull requests always run on GitHub-hosted runners. The Windows build always runs on GitHub-hosted runners.

To confirm where a job ran, open the job log: the "Set up job" step shows the runner name.

## 5. Stop and destroy the runner

```bash
./scripts/runner-down.sh dev
```

What happens:

1. Sets `USE_SELF_HOSTED=false`, so new jobs go to GitHub-hosted runners.
2. Removes the runner from GitHub.
3. Runs `terraform destroy` and asks you to type `yes` (or pass `-auto-approve`).

If you forget, the instance powers itself off after 4 hours. A powered-off instance still costs a little for its disk until you run `runner-down.sh`.

---

## 6. Troubleshooting

### `./scripts/...: No such file or directory`

You're not in the repository root. `cd` to the folder that contains `pom.xml`, or from inside `scripts/` run `./runner-up.sh dev`.

### `Error: GitHub CLI is not logged in`

`gh` has no token in this terminal. Repeat [section 2](#2-log-in-to-github-every-new-terminal). If `gh auth status` still says you're not logged in, check that `GH_TOKEN` was set in the **same** window you're running the script from.

To check what `read` received without printing the token:

```bash
echo "length: ${#GH_TOKEN}"
```

`0` means the paste didn't work; a fine-grained token is about 93 characters and starts with `github_pat_`.

### `HTTP 403` or `Resource not accessible by personal access token`

The token is missing a permission. Check **Administration** and **Variables** are both **Read and write**, and that the token includes this repository.

### `Error: Unsupported Terraform Core version`

Terraform is older than 1.10. See [1.1](#11-install-terraform-110-or-later).

### `Error: state bucket ... not found`

Run `./scripts/setup-runner-backend.sh` once. Also check `aws sts get-caller-identity` shows the same AWS account as before; the bucket name includes the account ID.

### Runner never comes online

`runner-up.sh` stops after 10 minutes and prints a command for the instance's boot log. `USE_SELF_HOSTED` is left unchanged, so CI keeps working. To read the log later:

```bash
cd terraform/runner && terraform output -raw bootstrap_log_command
```

Run the printed command and look near the end for the first error. The registration token expires after an hour, so after fixing the cause, run `runner-up.sh` again for a fresh one (it replaces the instance).

### Jobs stuck on "Waiting for a runner to pick up this job"

`USE_SELF_HOSTED` is `true` but the runner is offline (destroyed by hand, powered off by the 4-hour limit, or crashed). Switch CI back and re-run the job:

```bash
gh variable set USE_SELF_HOSTED --body false
```

Then cancel the stuck run and click **Re-run jobs**.

### `runner-down.sh`: "couldn't remove the runner"

The runner is in the middle of a job. Wait for it to finish (or cancel it in the Actions tab), then run `runner-down.sh` again.

### Shell access to the instance

Requires the [AWS Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html).

```bash
cd terraform/runner && terraform output -raw ssm_session_command
```

Run the printed command. Useful once connected:

```bash
sudo systemctl status 'actions.runner.*'      # runner service
sudo journalctl -u 'actions.runner.*' -n 100  # runner logs
```

---

## 7. Emergency cleanup (Terraform state lost or broken)

Use this only if `runner-down.sh` can't run. Names below assume the `dev` environment.

**1. Switch CI back to GitHub-hosted runners**

```bash
gh variable set USE_SELF_HOSTED --body false
```

**2. Remove the runner from GitHub**

```bash
gh api repos/{owner}/{repo}/actions/runners --jq '.runners[] | "\(.id) \(.name) \(.status)"'
gh api -X DELETE repos/{owner}/{repo}/actions/runners/<id>
```

`gh` fills in `{owner}/{repo}` from the current repository.

**3. Terminate the instance**

```bash
aws ec2 describe-instances --region us-west-2 \
  --filters "Name=tag:Name,Values=author-books-api-gh-runner-dev" \
            "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "Reservations[].Instances[].InstanceId" --output text

aws ec2 terminate-instances --region us-west-2 --instance-ids <instance-id>
aws ec2 wait instance-terminated --region us-west-2 --instance-ids <instance-id>
```

**4. Delete the security group and IAM resources**

```bash
SG_ID=$(aws ec2 describe-security-groups --region us-west-2 \
  --filters "Name=group-name,Values=author-books-api-gh-runner-dev" \
  --query "SecurityGroups[0].GroupId" --output text)
aws ec2 delete-security-group --region us-west-2 --group-id "$SG_ID"

aws iam remove-role-from-instance-profile \
  --instance-profile-name author-books-api-gh-runner-dev --role-name author-books-api-gh-runner-dev
aws iam delete-instance-profile --instance-profile-name author-books-api-gh-runner-dev
aws iam detach-role-policy --role-name author-books-api-gh-runner-dev \
  --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
aws iam delete-role --role-name author-books-api-gh-runner-dev
```

**5. If the state file exists but is wrong**, remove it so the next `runner-up.sh` starts clean:

```bash
aws s3 rm "s3://author-books-api-tfstate-$(aws sts get-caller-identity --query Account --output text)/runner/dev/terraform.tfstate"
```

The bucket is versioned, so an older copy can still be recovered from the S3 console if needed.
