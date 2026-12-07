# Meditrack CI/CD lab runbook

## Workflow

```mermaid
flowchart TD
  A[GitHub push or pull request] --> B[Install dependencies and run unit tests]
  B --> C[Build frontend and container images]
  C --> D[Scan with Trivy and smoke-test against MySQL]
  D --> E{Successful main run?}
  E -->|Yes| F[Publish container images and digest manifest]
  E -->|No| G[Keep current deployment]
  F --> H[Jenkins polls GitHub over HTTPS]
  H --> I[Pull exact digests and update application containers]
  I --> J{Frontend and database healthy?}
  J -->|Yes| K[Record deployed commit]
  J -->|No| L[Restore previous image pair]
```

GitHub Actions publishes the validated images to `dileepanayanajith/meditrack-frontend` and `dileepanayanajith/meditrack-backend` on Docker Hub when the repository secret `DOCKERHUB_TOKEN` is configured. The Docker Hub token needs Read and Write permissions. With no Docker Hub token configured, GitHub Actions publishes to GHCR. Both paths tag images with the full commit SHA and `latest`.

Jenkins polls every five minutes from inside the lab. It requires a successful Azure Pipelines check and GitHub Actions release for the checked-out main commit, then pulls the two SHA-256 digests from that release manifest. Public Docker Hub pulls use the registry without a login. The agent needs outbound HTTPS to GitHub and the registry in the manifest.

## Prepare the existing Ubuntu Lab PC

Run the setup as the OS user that runs the existing `rootless-docker` Jenkins agent. If packages are missing, a Lab PC administrator can install them with `sudo apt-get update && sudo apt-get install -y gh jq curl util-linux`. Keep the existing rootless Docker installation and Compose plugin. Use Docker Compose v2.24.4 or later.

```bash
command -v git docker gh jq curl flock
whoami
docker context show
docker compose version
docker compose -p meditrack ps
install -d -m 700 "$HOME/.config/meditrack" "$HOME/.local/state/meditrack"
```

Create `$HOME/.config/meditrack/lab.env` with mode `600`, using the values from the existing private deployment environment. Keep the live database and JWT settings and the existing frontend port. Check the variable names in `.env.docker.example`. If the existing service was configured from the example, check which values the current MySQL instance accepts before the cutover. Use only synthetic data for the demo.

```bash
umask 077
touch "$HOME/.config/meditrack/lab.env"
chmod 600 "$HOME/.config/meditrack/lab.env"
```

From the current Meditrack checkout, verify MySQL and capture a pre-cutover backup on lab storage. The command reads the password inside the running MySQL container.

```bash
umask 077
envfile="$HOME/.config/meditrack/lab.env"
docker compose -p meditrack --env-file "$envfile" ps
backup="$HOME/.local/state/meditrack/pre-cutover-$(date -u +%Y%m%dT%H%M%SZ).sql"
docker compose -p meditrack --env-file "$envfile" exec -T mysql sh -c \
  'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --single-transaction --no-tablespaces "$MYSQL_DATABASE"' > "$backup"
test -s "$backup"
```

In Jenkins, configure the existing Pipeline script from SCM to use the Meditrack repository, branch `*/main`, and script path `Jenkinsfile`. Keep the `rootless-docker` agent label and remove any duplicate standalone polling trigger for this job. Add these credentials through the Jenkins UI at job or folder scope.

| Jenkins ID | Credential type | Value |
| --- | --- | --- |
| `meditrack-actions-read` | Secret text | GitHub fine-grained token limited to Meditrack with Actions read access. This reads successful run metadata and downloads the digest manifest. |
| `meditrack-ghcr-pull` | Username with password | GitHub username and a classic GitHub token with only `read:packages`. Jenkins uses this token for GitHub commit checks and when pulling an older GHCR release. The account needs package access for GHCR pulls. |

Save the job and select **Build Now** after the new pipeline reaches main. Then check its console for the Actions run ID and commit SHA. Every following job polls on its own schedule.

## Health and rollback

The deployment retains the current MySQL container and volume. Jenkins checks MySQL health before replacing the application containers. After replacing them, Jenkins checks the frontend and the proxied API response for a live MySQL connection. If verification fails, it restores the former frontend and backend images and reports the failed SHA. Image rollback keeps the database volume. A schema recovery, if needed, uses the pre-cutover database backup.

On the same Lab PC and as the agent user, run the following from a current Meditrack checkout to restore the previous recorded application images manually.

```bash
bash deploy.sh rollback
```

## Evaluation checklist

1. Open the Meditrack CI run and show frontend and backend unit tests, Docker builds, both Trivy scans, and the Compose smoke test.
2. Show that the pull request runs validation and skips publishing. Open the successful main workflow and Azure check for the same commit. Show both SHA tags in Docker Hub and their digests in the release manifest.
3. Open Jenkins locally and match the deployed SHA to the main run. Verify the frontend and the proxied API using the actual configured frontend port. The default is 8081.

```bash
curl -fsS http://127.0.0.1:8081/ >/dev/null
curl -fsS http://127.0.0.1:8081/api/health | jq -e '.status == "online" and .database == "connected"'
```

4. On the synthetic demo stack, show a controlled rollback after at least one successful release. Verify both health checks again and confirm that the database remains available.
