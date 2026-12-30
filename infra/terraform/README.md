# Meditrack Azure deployment

GitHub main is polled by Jenkins on the Lab PC. Jenkins tests, builds, scans and smoke-tests the application. When both images are available on Docker Hub, Meditrack-CI triggers the Meditrack-CD Jenkins job with the commit SHA and the two immutable image references. Meditrack-CD deploys that release to the Azure Ubuntu VM with Ansible. The Azure DevOps pipeline remains available as a manual backup.

## Provision and bootstrap

Use an approved Azure subscription and an existing resource group. The sample plan allocates an Ubuntu VM, a disk and a public IP. Check the selected region, quota and cost before applying. If the university assigned an existing VM, use its deployment address and run the bootstrap step without provisioning a second VM.

The operator and Azure CD agent need stable, approved source addresses that can reach the VM's SSH port. Restrict the demo frontend on port 8081 to its audience. The deployment stack keeps MySQL and the backend on the Compose network.

From the repository root, authenticate to the approved subscription and set the Terraform inputs for that environment.

```bash
az login
az account set --subscription '<approved-subscription-id>'
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export TF_VAR_resource_group_name='<approved-resource-group>'
export TF_VAR_admin_ssh_public_key="$(cat /path/to/meditrack-deploy.pub)"
export TF_VAR_ssh_source_cidrs='["203.0.113.10/32", "203.0.113.11/32"]'
export TF_VAR_demo_source_cidrs='["203.0.113.10/32"]'
terraform -chdir=infra/terraform init
terraform -chdir=infra/terraform validate
terraform -chdir=infra/terraform plan -out=meditrack.tfplan
terraform -chdir=infra/terraform apply meditrack.tfplan
terraform -chdir=infra/terraform output
```

Replace the example CIDRs with the real approved addresses. Keep Terraform state and plan files private. Register the Azure resource providers through the subscription owner if needed. Verify the VM host key from a trusted Azure console before adding it to your SSH known-hosts file.

To provision in a different region from the existing resource group, set `TF_VAR_deployment_location` to the Azure region code and `TF_VAR_vm_size` to an available size in that region before planning.

Run the one-time Ansible bootstrap from the repository root with a controller that can reach the VM.

```bash
host="$(terraform -chdir=infra/terraform output -raw deployment_host)"
user="$(terraform -chdir=infra/terraform output -raw deployment_user)"
ansible-playbook -i "$host," -u "$user" --private-key /path/to/meditrack-deploy ansible/bootstrap.yml
```

The playbook installs Docker and generates environment values once on the target. The database volume is preserved across app releases. The existing Compose seed is intended for the demo environment.

## Configure Azure CD (manual backup)

Before queueing a backup run, confirm that no Meditrack-CD build is active in Jenkins. The two systems do not share a lock.

1. Create a pipeline named **Meditrack-CD** using GitHub and the existing YAML file `azure-pipelines-cd.yml`. Note its numeric definition ID.
2. Set up an authorized Linux deployment agent in the `meditrack-cd` pool. It needs Git, SSH, Python 3 with venv support, outbound access to GitHub and Python/Ansible package repositories, and SSH reachability to the VM.
3. Create the `meditrack-azure` environment and add an **Exclusive lock** check so competing releases cannot update the host concurrently.
4. Authorize the pipeline to use the `meditrack-cd` variable group and the Secure File `meditrack-deploy-key`. The secure file is the SSH private key matching the VM's authorized public key. Set these variable-group values.

| Variable | Value |
| --- | --- |
| `MEDITRACK_HOST` | VM IP or DNS name |
| `MEDITRACK_SSH_USER` | VM user that can run the deployment tasks with sudo |
| `MEDITRACK_KNOWN_HOSTS` | Verified SSH known-hosts entry for that IP or DNS name |

Limit authorization to queue the CD pipeline to the intended operators and Jenkins identity. Only Jenkins releases from the current main SHA should enter this flow.

## Configure Jenkins CI on the Lab PC

Create a separate **Meditrack-CI** job using **Pipeline script from SCM**, the Meditrack GitHub repository, branch `*/main`, and script path `Jenkinsfile.ci`. The registered `rootless-docker` agent needs Docker, Compose with `!reset` support, Git, Bash, curl, OpenSSL and jq. Run the job once after setup to register its SCM polling trigger.

| Jenkins credential ID | Type | Value |
| --- | --- | --- |
| `meditrack-dockerhub-push` | Username with password | `dileepanayanajith` and a Docker Hub token with write access |

## Configure Jenkins CD on the Lab PC

The **Meditrack-CD** job uses **Pipeline script from SCM**, branch `*/main`, and script path `Jenkinsfile.cd`. Only Meditrack-CI can start a deployment. The agent also needs Docker Buildx, SSH, and Python 3 with venv support.

| Jenkins credential ID | Type | Value |
| --- | --- | --- |
| `meditrack-deploy-ssh` | SSH Username with private key | The VM deployment user and its private key |
| `meditrack-known-hosts` | Secret file | Verified SSH known-hosts entry for the VM |
| `meditrack-deploy-host` | Secret text | VM IP or DNS name, matching the known-hosts entry |

Meditrack-CD removes carriage returns from the pasted key, adds a missing final newline, and checks the key with `ssh-keygen -y` before Ansible starts. If the build stops with "not a usable private key", paste the whole key again, including its first and last lines, and make sure it has no passphrase. If SSH then reports `Permission denied (publickey)`, compare the key's fingerprint with the VM user's `authorized_keys` entry and check the username.

Meditrack-CD installs the Ansible collections from Galaxy, retrying five times with backoff. After each successful install it saves them to `~/.cache/meditrack/ansible-collections/<key>` on the agent, where the key is a hash of `ansible/requirements.yml`. Set `MEDITRACK_ANSIBLE_CACHE` to use another location. If Galaxy is still unavailable, the build restores the cached copy and checks it offline against `ansible/requirements.yml`, and fails if it does not match. When there is no cache yet, seed it as the agent user by installing the pinned collections from their upstream release tags with `ansible-galaxy collection install --no-deps` into that directory.

Meditrack-CI pushes both images under the tag `jenkins-<commit SHA>`, and Meditrack-CD requires the digests it receives to match that tag exactly. GitHub Actions also pushes the plain commit SHA and `latest` tags to the same repositories, so Jenkins does not use those. Meditrack-CD retries failed registry lookups five times. A digest mismatch fails at once, and every validation failure states its reason.

Meditrack-CD can only be started by Meditrack-CI, so a new deployment needs a new commit on main. Do not run the Azure DevOps backup while a Meditrack-CD build is active, because the two do not share a lock.

For the demo, push a visible login-page change to main. Show Jenkins test/build results and its `release.json` artifact, the `jenkins-<commit SHA>` tag in both Docker Hub repositories, the Meditrack-CD build and its Ansible result, and the updated app on the Azure VM. Compare the same SHA throughout. After end-to-end verification, disable the old Lab deployment job's schedule and the old GitHub Actions publish trigger so they no longer compete with the new flow.
