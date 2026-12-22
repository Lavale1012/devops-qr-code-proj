# QR Code Generator: CI/CD on AWS with GitHub Actions and Terraform

[![Terraform-CI-CD](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/terraform-ci-cd.yml/badge.svg?branch=main)](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/terraform-ci-cd.yml)
[![API-CI-CD](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/api-ci-cd.yml/badge.svg?branch=main)](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/api-ci-cd.yml)
[![Frontend-CI-CD](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/frontend-ci-cd.yml/badge.svg?branch=main)](https://github.com/Lavale1012/devops-qr-code-proj/actions/workflows/frontend-ci-cd.yml)

A small web app that turns URLs into QR codes, used as the workload for a DevOps pipeline on AWS. Every pull request is linted, tested and planned against AWS, and approved merges go live, **with no AWS keys stored in GitHub**.

## Highlights

- **Deployed on AWS:** the API runs on EKS behind a load balancer, and the front end is served from S3.
- **Keyless AWS access:** GitHub Actions signs in through OIDC and gets short-lived credentials.
- **Tested infrastructure:** 12 Terraform tests check the network, cluster, storage and bootstrap stack, using mocked providers so they need no AWS access.
- **Least-privilege CI:** pull requests get a read-only AWS role, apart from the Terraform state lock. A separate deploy role can only change the website's files.
- **Approved deployments:** changes to production wait for a manual approval after a merge to `main`.
- **Protected `main`:** changes need a pull request and passing checks. Force pushes are blocked.

**Tech stack:** GitHub Actions · Terraform · TFLint · AWS (EKS, ECR, S3, IAM, VPC) · Kubernetes · Helm · Docker · Python/FastAPI · Next.js

## The pipeline

Three workflows run on every pull request to `main`, and again after each merge. After a merge, the infrastructure and front-end workflows also deploy, once approved.

```mermaid
flowchart LR
    PR[Pull request] --> C[Format, lint, validate, test]
    C --> P[Plan]
    P <-->|OIDC, read-only role| AWS[(AWS)]
    P -->|main only| AI{Approval} --> AP[Terraform apply]
    PR --> AL[API: Ruff, pytest] --> AD[API: Docker build]
    PR --> FC[Front end: ESLint, build, Docker]
    FC -->|main only| PF[Preflight] --> AF{Approval} --> D[Deploy to S3]
```

### Infrastructure: [`terraform-ci-cd.yml`](.github/workflows/terraform-ci-cd.yml)

| Job | Runs on | What it does |
| --- | --- | --- |
| `format` | Every change | Checks formatting with `terraform fmt` |
| `lint` | Every change | Finds suspicious or unused code with TFLint |
| `validate` | Every change | Catches broken configuration without needing AWS access |
| `test` | Every change | Runs the Terraform tests for both stacks against mocked providers |
| `plan` | Every change | Compares the code with the real infrastructure and posts the plan on the pull request |
| `deploy` | `main` only, after approval | Runs `terraform apply` |

The first four jobs run in parallel. `plan` starts only if all of them pass, so code that fails a basic check never reaches AWS.

### API: [`api-ci-cd.yml`](.github/workflows/api-ci-cd.yml)

- **Ruff** catches syntax errors, undefined names and unused code.
- **pytest** runs the API tests with the S3 upload replaced, so they need no AWS access.
- **Docker** builds the image, starts it and checks `/health`.

### Front end: [`frontend-ci-cd.yml`](.github/workflows/frontend-ci-cd.yml)

| Job | Runs on | What it does |
| --- | --- | --- |
| `frontend-lint` | Every change | ESLint with the Next.js rules |
| `frontend-build` | Every change | Builds the static site |
| `frontend-docker` | Every change | Builds the image, starts it and checks the page loads |
| `preflight` | `main` only | Checks that the website bucket exists and the API is healthy |
| `deploy` | `main` only, after approval | Builds with the live API address, uploads to S3 and checks the site |

If the infrastructure is down, `preflight` leaves a notice and the deployment is skipped. To deploy once it is back, open **Actions → Frontend-CI-CD → Run workflow**.

## Design decisions

| Decision | Why |
| --- | --- |
| OIDC instead of access keys | There is no long-lived secret to leak or rotate. Only workflows in this repository can use the roles. |
| Read-only role for `plan` | A pull request can preview infrastructure changes but cannot make them. |
| Separate approval environments | Infrastructure changes and website releases are approved separately, and each deploy role works only in its own environment. |
| Terraform tests with mocked providers | Tests run in seconds on every pull request, cost nothing and need no credentials. |
| Remote state in S3 | State is versioned, encrypted and locked, so runs cannot overwrite each other. |
| Separate [`bootstrap`](infra/bootstrap) stack | The state bucket and CI roles survive when the main stack is destroyed. |
| IAM role for the API pods | Pods upload QR codes without access keys, and can write only to the QR code folder. |

## Architecture

```mermaid
flowchart LR
    U[Browser] --> FE[Next.js site on S3]
    U --> ALB[Load balancer] --> API[FastAPI on EKS, 2 replicas]
    API --> QR[(S3: QR codes)]
    ECR[ECR image registry] --> API
```

Terraform also uses Helm to install the AWS Load Balancer Controller, which creates the load balancer for the API.

| Path | Contents |
| --- | --- |
| [`.github/workflows`](.github/workflows) | CI and deployment pipelines |
| [`infra`](infra) | Terraform for AWS, with tests in [`infra/tests`](infra/tests) |
| [`infra/bootstrap`](infra/bootstrap) | One-time setup: state bucket and CI roles |
| [`k8s`](k8s) | Kubernetes manifests for the API |
| [`api`](api), [`front-end-nextjs`](front-end-nextjs) | Application code and Dockerfiles |
| [`scripts/destroy.sh`](scripts/destroy.sh) | Ordered AWS teardown with a `--dry-run` mode |

## Status and next steps

The front end deploys through the pipeline. Automated `terraform apply` is in progress, and the API is still deployed to EKS by hand.

- [x] Format, lint, validate, test and plan jobs for Terraform
- [x] Keyless AWS authentication from GitHub Actions
- [x] Lint, test and Docker checks for the API and front end
- [x] Front-end deployment to S3, with manual approval
- [ ] Apply Terraform after merge, with manual approval (workflow written, AWS role next)
- [ ] Build the API image and push it to ECR
- [ ] Package the API as a Helm chart and deploy it to EKS automatically
- [ ] Monitor the API with Prometheus, with alerts for failures

## Run it yourself

**Run the infrastructure checks and tests** (needs Terraform and TFLint, but no AWS account):

```bash
cd infra
terraform fmt -check -recursive
tflint --init && tflint
terraform init -backend=false && terraform validate
terraform test
```

**Start the app** (needs Docker):

```bash
docker compose up --build --no-deps api frontend
```

The site runs at `http://localhost:3000` and the API health check at `http://localhost:8000/health`. Generating a QR code also needs S3-compatible storage, configured through the `api` environment variables in [`docker-compose.yml`](docker-compose.yml).

## Credits

The original application is by [Rishab Kumar](https://github.com/rishabkumar7/devops-qr-code), from the DevOps Capstone Project. The CI/CD pipeline, Terraform, tests, Kubernetes manifests and container setup in this fork are by [Lavale1012](https://github.com/Lavale1012).

## License

[MIT](./LICENSE)
