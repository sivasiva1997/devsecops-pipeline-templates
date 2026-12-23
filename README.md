# DevSecOps Pipeline Templates

> Production-style Jenkins and GitHub Actions pipeline templates with security gates built in — not bolted on. Snyk, SonarQube and OWASP ZAP checks run on every build; passing images are deployed to Amazon ECS Fargate with automated rollback.

## Overview

Most CI/CD pipelines ship fast but check security late (or never). These templates shift security left: dependency, code-quality, container and dynamic-application scans are pipeline stages with clear pass/fail gates, so a vulnerable build stops before it reaches production — while a clean build deploys in minutes with no manual steps.

Two equivalent implementations are provided so teams can use whichever CI platform they already run:

- **Jenkins** — declarative `Jenkinsfile` with shared-library style stages
- **GitHub Actions** — reusable workflow YAML with OIDC-based AWS authentication (no long-lived keys)

## Architecture

```text
Developer push / PR
        │
        ▼
┌─────────────────────────────────────────────────────────────┐
│ CI: Checkout → Build → Unit tests                           │
│     → Snyk (dependencies + container)                       │
│     → SonarQube (SAST + quality gate)                       │
│     → Docker build → push to Amazon ECR (image scanning)    │
│     → OWASP ZAP baseline scan against staging               │
└──────────────────────────────┬──────────────────────────────┘
                               ▼  (all gates green)
┌─────────────────────────────────────────────────────────────┐
│ CD: ECS Fargate rolling / blue-green deployment             │
│     → health checks + smoke tests                           │
│     → automatic rollback to previous task definition        │
│       if alarms fire or smoke tests fail                    │
└─────────────────────────────────────────────────────────────┘
```

## Features

- **Security gates with thresholds** — fail the build on high/critical Snyk findings, a red SonarQube quality gate, or high-risk ZAP alerts; warnings are reported, not hidden.
- **Container security** — minimal base images, non-root user, ECR scan-on-push, immutable image tags (commit SHA).
- **Keyless AWS access** — GitHub Actions OIDC / Jenkins IAM role assumption; no stored AWS access keys.
- **Safe deployments** — ECS Fargate rolling updates with deployment circuit breaker and automatic rollback; previous task definition retained for one-click revert.
- **Environment promotion** — dev → staging → production with manual approval before production.
- **Notifications & audit** — Slack/email build summaries, scan reports archived as artifacts, every deploy traceable to a commit.
- **Secrets hygiene** — credentials from Jenkins credentials store / GitHub Environments and AWS Secrets Manager; nothing secret in the repo.

## Tech Stack

| Layer | Tools |
| --- | --- |
| CI/CD | Jenkins (declarative pipelines), GitHub Actions |
| Security scanning | Snyk (SCA + container), SonarQube (SAST), OWASP ZAP (DAST), Amazon ECR image scanning |
| Build | Docker, Maven/Gradle or npm (language-agnostic stages) |
| Deploy | Amazon ECS Fargate, Application Load Balancer, CloudWatch alarms |
| AWS auth | IAM roles, OIDC federation |

## How It Works

1. A push or pull request triggers the pipeline.
2. Code is built and unit-tested; Snyk scans dependencies and SonarQube analyses code quality and vulnerabilities.
3. If gates pass, a Docker image is built, tagged with the commit SHA, scanned, and pushed to ECR.
4. The image is deployed to staging on ECS Fargate; OWASP ZAP runs a baseline DAST scan against it.
5. After approval, the same image (never rebuilt) is promoted to production with a rolling/blue-green deployment.
6. CloudWatch alarms and smoke tests watch the new version; any failure triggers automatic rollback to the previous task definition and notifies the team.

## Getting Started

1. Copy the Jenkinsfile or workflow YAML into your service repository.
2. Create the IAM role for CI (OIDC trust for GitHub Actions, or instance/agent role for Jenkins) with least-privilege ECR + ECS permissions.
3. Add Snyk and SonarQube tokens to your CI secret store; set gate thresholds to your risk appetite.
4. Point the deploy stage at your ECS cluster/service and ALB target groups.
5. Run once in staging, verify rollback by deploying a deliberately failing health check.

## Roadmap

- [ ] Terraform module for the ECS service + pipeline IAM roles
- [ ] SBOM generation and image signing (cosign) with admission checks
- [ ] Trivy/Grype alternative scanner stage
- [ ] Canary deployments with metric-based promotion (CodeDeploy)

## Author

**J Siva Jegathesan** — Senior AWS DevOps Engineer | Cloud Security Engineer
[LinkedIn](https://www.linkedin.com/in/siva-j) · Chennai, India
