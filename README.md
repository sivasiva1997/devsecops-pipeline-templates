# DevSecOps Pipeline Templates

Production-style DevSecOps pipeline templates for containerised apps deployed to
**Amazon ECS Fargate** — the same security gates implemented twice, once for
**Jenkins** and once for **GitHub Actions**, so you can pick your CI system and
keep the same release discipline.

> Templates, not a turnkey app: replace every `TODO` / placeholder (account ID
> `111122223333`, `my-app`, `staging.example.com`, role names) with your own
> values. No secrets are committed anywhere in this repo.

**Author:** J Siva Jegathesan — Senior AWS DevOps / Cloud Security Engineer
· [Portfolio](https://sivasiva1997.github.io)
· [LinkedIn](https://www.linkedin.com/in/siva-j)
· [GitHub](https://github.com/sivasiva1997)

---

## What's in here

```
.
├── Jenkinsfile                        # Declarative Jenkins pipeline
├── .github/workflows/devsecops.yml    # Equivalent GitHub Actions workflow
├── ecs/task-definition.json           # Fargate task definition example
├── scripts/
│   ├── deploy.sh                      # Register revision + update service + wait
│   └── rollback.sh                    # Roll back to previous/specified revision
└── .gitignore
```

## Security gates — what runs where

Both pipelines run the same gates in the same order. A failing gate stops the
release before anything reaches ECS.

| # | Stage | Tool | Gate behaviour |
|---|-------|------|----------------|
| 1 | Checkout | Git | — |
| 2 | Build | your stack | Build must succeed |
| 3 | Unit tests | your stack | Tests must pass; JUnit reports published (Jenkins) |
| 4 | **SAST** | SonarQube | Quality gate must pass (`waitForQualityGate` / quality-gate action) |
| 5 | **SCA** | Snyk | Fails on **high/critical** dependency vulnerabilities (`--severity-threshold=high`) |
| 6 | Docker build | Docker | Image tagged `<build>-<short-sha>` |
| 7 | **Image scan** | Trivy (Snyk container alternative included) | Fails on fixable **HIGH/CRITICAL** findings |
| 8 | Push | Amazon ECR | Scan-on-push enabled when the repo is auto-created (Jenkins) |
| 9 | **DAST** | OWASP ZAP baseline | Passive scan against staging; report archived as artifact |
| 10 | Deploy | ECS Fargate | New task definition revision registered, service updated, waits for stability |
| 11 | Smoke test | `curl /health` | Retried 5×; failure triggers rollback |
| 12 | **Rollback** | `scripts/rollback.sh` | Automatic on post-deploy failure (see below) |

Notes:

- In GitHub Actions, pull requests run tests + SAST/SCA only — image push,
  DAST, and deploy run on `main` pushes and manual dispatch.
- The ZAP baseline is passive (safe against staging). To gate harder, remove
  `-I` in the Jenkinsfile / set `fail_action: true` in the workflow, and tune a
  ZAP rules file for your app.
- Trivy uses `--ignore-unfixed` so you are not blocked by vulnerabilities with
  no available fix; remove it if your policy requires failing on those too.

---

## Option A — Jenkins

### Prerequisites on the agent

- Docker, AWS CLI v2, `jq`, `curl`
- `sonar-scanner` CLI, `snyk` CLI, `trivy`
- Jenkins plugins: Pipeline, Git, JUnit, SonarQube Scanner, AWS Credentials
  (or the Amazon Web Services SDK / credentials binding), Workspace Cleanup

### Jenkins setup

1. **SonarQube server:** Manage Jenkins → System → SonarQube servers → add a
   server named `SonarQube` with your SonarQube URL. In SonarQube, add a
   webhook pointing at `https://<jenkins>/sonarqube-webhook/` so the quality
   gate stage can resume.
2. **Credentials** (Manage Jenkins → Credentials). The Jenkinsfile references
   these IDs only — values never appear in the repo:

   | Credential ID | Type | Used for |
   |---|---|---|
   | `aws-ecs-deployer` | AWS access key/secret (or IAM role) | ECR push, ECS deploy/rollback |
   | `sonarqube-token` | Secret text | SonarQube analysis |
   | `snyk-token` | Secret text | Snyk SCA |

   Prefer an IAM role on the agent (instance profile / IRSA-style) over static
   keys where possible; if you use static keys, scope them to ECR + ECS only.
3. **Job:** create a Pipeline job → *Pipeline script from SCM* → point at this
   repo. The `Jenkinsfile` at the root is picked up automatically.
4. **Parameters:** region, account ID, ECR repository, ECS cluster/service,
   task family, staging URL, and toggles for DAST/deploy are exposed as build
   parameters — set your real defaults in the `parameters` block.

### Customise the Jenkinsfile

- Replace the `Build` and `Unit Tests` placeholder `sh` steps with your stack's
  commands (examples for Maven/npm/pytest are in comments).
- Set `SONAR_PROJECT_KEY` and make sure a `sonar-project.properties` (or the
  `-Dsonar.*` flags) matches your project layout.

---

## Option B — GitHub Actions

### AWS OIDC setup (no long-lived AWS keys)

The workflow authenticates to AWS with OpenID Connect
(`aws-actions/configure-aws-credentials` + `role-to-assume`), so there are no
AWS access keys stored in GitHub.

1. In IAM, create an OIDC identity provider (once per account):
   - Provider URL: `https://token.actions.githubusercontent.com`
   - Audience: `sts.amazonaws.com`
2. Create an IAM role (e.g. `github-actions-ecs-deployer`) with a trust policy
   scoped to your repository and branch:

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [
       {
         "Effect": "Allow",
         "Principal": {
           "Federated": "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
         },
         "Action": "sts:AssumeRoleWithWebIdentity",
         "Condition": {
           "StringEquals": {
             "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
           },
           "StringLike": {
             "token.actions.githubusercontent.com:sub": "repo:<owner>/<repo>:ref:refs/heads/main"
           }
         }
       }
     ]
   }
   ```

   Replace `111122223333` and `<owner>/<repo>` with yours. Tighten the `sub`
   condition as far as your workflow allows (branch and/or environment).
3. Attach a least-privilege policy to the role covering only what the pipeline
   does: ECR push to your repository (`ecr:GetAuthorizationToken`,
   `ecr:BatchCheckLayerAvailability`, `ecr:InitiateLayerUpload`,
   `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage`),
   ECS deploy (`ecs:RegisterTaskDefinition`, `ecs:UpdateService`,
   `ecs:DescribeServices`, `ecs:DescribeTaskDefinition`), and `iam:PassRole`
   for the ECS execution/task roles (scoped to those two role ARNs).
4. Put the role ARN in the workflow's `role-to-assume` fields (three places:
   build-scan-push, deploy, rollback jobs).

### Required secrets and variables

Repository → Settings → Secrets and variables → Actions:

| Name | Kind | Required | Purpose |
|---|---|---|---|
| `SONAR_TOKEN` | Secret | Yes | SonarQube analysis token |
| `SONAR_HOST_URL` | Secret | Yes | e.g. `https://sonar.example.com` |
| `SNYK_TOKEN` | Secret | Yes | Snyk API token |
| — AWS keys — | — | **No** | OIDC role assumption instead; nothing to store |

Everything else (region, ECR repo, cluster/service, staging URL) lives in the
workflow `env:` block — move any of it to repository *variables*
(`vars.AWS_REGION`, etc.) if you prefer not to edit the YAML per environment.

### Customise the workflow

- Add your stack setup (`actions/setup-node`, `setup-java`, `setup-python`, …)
  and real build/test commands in the `test` job.
- Pick the Snyk action variant for your stack (`snyk/actions/node`,
  `.../maven`, `.../gradle`, `.../python`, …).
- Set `CONTAINER_NAME` to match `containerDefinitions[0].name` in
  `ecs/task-definition.json` — the render action looks the container up by name.

---

## ECS deploy + rollback flow

`ecs/task-definition.json` is a Fargate example: `awsvpc` networking,
512 CPU / 1024 MiB, container port 8080, `awslogs` logging to `/ecs/my-app`,
a container health check on `/health`, an execution role and a task role
(placeholder ARNs with example account `111122223333`), and an example
Secrets Manager–backed secret. Adjust CPU/memory (valid Fargate combinations),
ports, environment, and roles for your service.

Deploy (both pipelines):

1. Capture the task definition ARN currently running on the service.
2. Render a new revision with the freshly pushed image
   (`jq` in Jenkins/`scripts/deploy.sh`;
   `amazon-ecs-render-task-definition` in GitHub Actions).
3. `register-task-definition` → `update-service --force-new-deployment`.
4. Wait for the service to stabilise (`aws ecs wait services-stable` /
   `wait-for-service-stability: true`).
5. Smoke-test the health endpoint.

Rollback:

- **Automatic:** if anything fails after the deploy starts (stability wait or
  smoke test), Jenkins' `post { failure { ... } }` block and the GitHub
  Actions `rollback` job both call `scripts/rollback.sh` with the captured
  previous task definition ARN, then wait for stability again.
- **Manual:**

  ```bash
  # Roll back to the previous revision of the running family
  ./scripts/rollback.sh --cluster my-app-cluster --service my-app-service

  # Roll back to an exact revision
  ./scripts/rollback.sh --cluster my-app-cluster --service my-app-service \
      --task-definition arn:aws:ecs:ap-south-1:111122223333:task-definition/my-app:42

  ./scripts/rollback.sh --help
  ```

- **Manual deploy** (same flow the pipelines use):

  ```bash
  ./scripts/deploy.sh --cluster my-app-cluster --service my-app-service \
      --image 111122223333.dkr.ecr.ap-south-1.amazonaws.com/my-app:42-abc1234
  ```

Both scripts use `set -euo pipefail`, validate arguments, and print the
previous revision so you always know what to roll back to.

> Tip: enable the ECS **deployment circuit breaker** with automatic rollback on
> your service as a second safety net — it rolls back failed deployments even
> if the pipeline itself dies mid-deploy.

---

## Customisation checklist

- [ ] Replace account ID `111122223333`, region, ECR repo, cluster/service,
      task family, and container name everywhere (Jenkinsfile parameters,
      workflow `env:`, task definition ARNs).
- [ ] Replace build/test placeholders with your stack's commands.
- [ ] Set SonarQube project key, host URL, and token; Snyk token.
- [ ] Point `STAGING_URL` at a real staging deployment with a `/health` endpoint.
- [ ] Create the ECS cluster/service, ALB target group, execution/task roles,
      and CloudWatch log group (or let `awslogs-create-group` create it).
- [ ] Decide gate strictness: ZAP warnings, Trivy unfixed CVEs, Snyk threshold.
- [ ] Add environments/approvals (GitHub Environments, Jenkins `input`) before
      production if this template targets prod rather than staging.

## License

MIT — use, adapt, and ship.
