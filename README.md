# code-server on AWS ECS Fargate

This project deploys **code-server** to AWS using containerised infrastructure.

The environment is provisioned using **Terraform** and runs on **ECS Fargate** behind an **Application Load Balancer with HTTPS termination**.

The goal of this project was to build a production-style container deployment using AWS networking, load balancing, infrastructure as code, and CI/CD automation.

---

# Live Demo

URL:  
https://tm.nahim-dev.com


---

# Architecture

Request flow:

Client → Route53 → ALB (HTTPS 443) → Target Group (HTTP 8080) → ECS Fargate Task → code-server

## Architecture Diagram

<p align="center">
  <img width="795" height="622" alt="Screenshot 2026-06-10 at 11 45 34" src="https://github.com/user-attachments/assets/b6baecfb-f438-453c-9154-4d6b13499f4e" />
</p>



---

# Tech Stack

- AWS ECS Fargate
- Application Load Balancer
- Amazon Route53
- AWS Certificate Manager (ACM)
- Amazon VPC
- Terraform
- Docker
- Amazon ECR
- GitHub Actions
- code-server

---

# Local Setup

Clone the repository:

```bash
git clone https://github.com/Nahim2003/code-server.git
cd code-server
```

Build the Docker image:

```bash
docker build -t ecs-codeserver .
```

Run the container locally:

```bash
docker run -p 8080:8080 ecs-codeserver
```

Open in browser:

```
http://localhost:8080
```

---

# Project Structure

```
.
├── .github/workflows
│   ├── build-and-push.yml
│   ├── deploy-infra.yml
│   └── destroy-infra.yml
├── infra
│   ├── environments
│   │   └── dev.tfvars
│   ├── modules
│   │   ├── acm
│   │   ├── alb
│   │   ├── ecs
│   │   ├── iam
│   │   └── vpc
│   ├── backend.tf
│   ├── dns.tf
│   ├── main.tf
│   ├── oidc.tf
│   ├── outputs.tf
│   ├── provider.tf
│   └── variables.tf
├── wrapper
│   ├── code-server
│   ├── package.json
│   └── package-lock.json
├── Dockerfile
├── start.sh
└── README.md
```

---

## Deployment Flow

1. The S3 state bucket and the ECR repository are created once and persist between deployments.
2. Terraform creates the GitHub OIDC role, which GitHub Actions assumes to authenticate to AWS.
3. Terraform provisions the AWS infrastructure:
   - VPC and two public subnets across two availability zones
   - Application Load Balancer with an HTTPS listener
   - ACM certificate, validated through DNS
   - ECS cluster, task definition and Fargate service
   - IAM roles for ECS task execution
   - Route 53 alias record pointing `tm.nahim-dev.com` at the load balancer
4. A Docker image is built and pushed to Amazon ECR.
5. The ECS Fargate service pulls the image from ECR.
6. The Application Load Balancer routes HTTPS traffic to the ECS task.
7. The container runs code-server on port 8080.
8. ALB health checks on `/login` confirm the container is healthy.

---

## Key Configuration

code-server bind address:

```
0.0.0.0:8080
```

Target group configuration:

```
Type: ip
Port: 8080
```

Health check configuration:

```
Path: /login
Success codes: 200-399
```

ECS task size:

```
CPU: 256 (0.25 vCPU)
Memory: 512 MB
```

> 512 MB turned out to be too small for code-server. The task was OOM-killed during use, which caused 503 errors from the load balancer until ECS replaced it. Increase the CPU and memory in the ECS module's task definition (Fargate only allows certain CPU and memory pairs) for stable use.

HTTPS is terminated at the Application Load Balancer using ACM certificates.

Docker image is built for:

```
linux/amd64
```

This is required for ECS Fargate.

---

## Deploy Infrastructure

The infrastructure is deployed with Terraform and GitHub Actions. GitHub Actions authenticates to AWS using OIDC, so no long-lived AWS access keys are stored in GitHub.

### Prerequisites

- AWS CLI configured with credentials that can create IAM, ECS, ALB, VPC, ACM and Route 53 resources
- Terraform installed
- A public Route 53 hosted zone for your domain (this project uses `nahim-dev.com`)
- An S3 bucket for Terraform state, matching the name in `infra/backend.tf`:

```bash
aws s3api create-bucket --bucket ecs-codeserver-tf-state-nahim --region us-east-1
aws s3api put-bucket-versioning --bucket ecs-codeserver-tf-state-nahim \
  --versioning-configuration Status=Enabled
```

### Step 1: Create the ECR repository

Terraform does not manage the ECR repository, so it must exist before the image is pushed. It is created once and survives `terraform destroy`.

```bash
aws ecr create-repository --repository-name ecs-codeserver --region us-east-1
```

### Step 2: Create the GitHub OIDC role

The OIDC provider and IAM role let GitHub Actions assume a role in AWS. Create just these three resources first:

```bash
cd infra
terraform init
terraform apply \
  -target=aws_iam_openid_connect_provider.github \
  -target=aws_iam_role.github_actions \
  -target=aws_iam_role_policy_attachment.github_actions_admin
```

The role ARN is printed as `github_actions_role_arn`:

```
arn:aws:iam::<ACCOUNT_ID>:role/github-actions-code-server
```

### Step 3: Configure GitHub secrets and variables

In the repository, go to **Settings → Secrets and variables → Actions**.

**Secrets**

| Name | Value |
|---|---|
| `AWS_ROLE_ARN` | The role ARN from Step 2 |
| `CODE_SERVER_PASSWORD` | The password used to log in to code-server |

**Variables** (under the Variables tab)

| Name | Value |
|---|---|
| `AWS_REGION` | `us-east-1` |
| `ECR_REPOSITORY` | `ecs-codeserver` |
| `ECS_CLUSTER` | `ecs-codeserver-tf-cluster` |
| `ECS_SERVICE` | `ecs-codeserver-tf-service` |

> Type each value by hand. Pasting can add a hidden trailing newline, which breaks the AWS CLI commands in the workflows.

### Step 4: Deploy the infrastructure

In **GitHub → Actions**, run **Deploy Infrastructure** from `main` and wait for it to finish. This provisions the VPC, subnets, Application Load Balancer, ACM certificate, ECS cluster and service, IAM roles, and the Route 53 alias record for `tm.nahim-dev.com`.

> Pushing changes under `infra/` also triggers this workflow automatically.

### Step 5: Build and push the Docker image

Run **Build and Push Docker Image** from `main`. It builds the image, pushes it to ECR, forces a new ECS deployment, and polls `/login` until the service is healthy.

### Step 6: Verify

```bash
curl -I https://tm.nahim-dev.com/login

aws ecs describe-services --region us-east-1 \
  --cluster ecs-codeserver-tf-cluster \
  --services ecs-codeserver-tf-service \
  --query "services[0].runningCount"
```

`runningCount` should be `1`, and the target group should show one healthy target.

### Step 7: Tear down

Destroy locally to avoid billing. The destroy workflow can fail on long runs because its temporary OIDC credentials expire.

```bash
cd infra
terraform destroy
```

Then confirm nothing is left running:

```bash
for region in us-east-1 eu-west-1 eu-west-2; do
  echo "=== $region ==="
  aws elbv2 describe-load-balancers --region $region \
    --query "LoadBalancers[].[LoadBalancerName,State.Code]" --output text
  aws ec2 describe-nat-gateways --region $region \
    --filter "Name=state,Values=available" \
    --query "NatGateways[].[NatGatewayId,State]" --output text
  aws ec2 describe-vpcs --region $region \
    --filters "Name=isDefault,Values=false" \
    --query "Vpcs[].[VpcId,State]" --output text
done
aws ecs list-clusters --region us-east-1 --output text
```

Empty output means all billable resources are gone. Destroying also removes the OIDC role, so repeat Step 2 on the next deployment.



---

# Build and Push Docker Image

Authenticate to ECR:

```
aws ecr get-login-password --region us-east-1 \
| docker login --username AWS --password-stdin <ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com
```

Build and push the container:

```
docker buildx build --platform linux/amd64 -t ecs-codeserver:latest .

docker tag ecs-codeserver:latest \
<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/ecs-codeserver:latest

docker push \
<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/ecs-codeserver:latest
```

---

# Force ECS Redeploy

```
aws ecs update-service \
--region us-east-1 \
--cluster ecs-codeserver-tf-cluster \
--service ecs-codeserver-tf-service \
--force-new-deployment
```

---

# Verify Deployment

```
curl -I https://tm.nahim-dev.com/login
```

Check target health:

```
aws elbv2 describe-target-health \
--region us-east-1 \
--target-group-arn <TARGET_GROUP_ARN>
```

---

# Live Demo

The deployment at `https://tm.nahim-dev.com` is torn down between sessions to avoid AWS charges, so the link only works while the infrastructure is running. See the screenshots and recording below.

Demo recording:


[recording-2026-03-03-15-16-01.webm](https://github.com/user-attachments/assets/f6d83835-a09f-4de5-bb1a-5926699e5fe6)




---

## CI/CD Pipeline

The project uses **GitHub Actions** with three workflows. They authenticate to AWS using **OIDC**: each run assumes an IAM role and receives temporary credentials, so no long-lived AWS access keys are stored in GitHub.

Workflows:

1. **Deploy Infrastructure** runs manually, or on a push that changes `infra/**`. It runs `terraform fmt -check`, `validate`, `plan` and `apply`, then forces an ECS deployment and health-checks the site.
2. **Build and Push Docker Image** runs manually, or on any push to `main`. It builds the Docker image, pushes it to ECR tagged `latest` and with the commit SHA, forces an ECS deployment, then polls `/login` until it returns 200.
3. **Destroy Infrastructure** runs manually and runs `terraform destroy`.

Pipeline flow:

1. Authenticate to AWS by assuming the GitHub OIDC role
2. Provision or update the infrastructure with Terraform
3. Build the image and push it to Amazon ECR
4. Force a new ECS deployment so the service pulls the new image
5. Poll `https://tm.nahim-dev.com/login` until the application reports healthy

> **Note:** the destroy workflow can fail on long runs because the temporary OIDC credentials expire mid-destroy. Teardown is done locally with `terraform destroy` instead.

---

# Pipeline Screenshots

## Build and Push Pipeline

<img width="1430" height="791" alt="Screenshot 2026-03-07 at 00 23 00" src="https://github.com/user-attachments/assets/8384ee59-9f84-4dd7-8dd1-910d6720c57c" />

## Deploy Infrastructure Pipeline

<img width="1436" height="697" alt="Screenshot 2026-03-07 at 00 27 04" src="https://github.com/user-attachments/assets/dac3f0b5-67aa-4912-9302-a1f9185605fe" />

## Destroy Infrastructure Pipeline

<img width="1437" height="694" alt="Screenshot 2026-03-11 at 00 03 26" src="https://github.com/user-attachments/assets/1732d3a9-7e13-403b-a899-6085e100a2d5" />

---

# Debugging Highlights

During development several real-world deployment issues were encountered:

- 502 / 503 / 504 errors caused by **port and health-check mismatches**
- WebSocket issues when accessing code-server through the load balancer
- Docker architecture mismatch between **ARM (local machine)** and **AMD64 (ECS runtime)**
- Target group misconfiguration causing tasks to register but fail health checks
- Terraform security group rule drift requiring **state cleanup**

---

# Lessons Learned

While building this project I encountered several infrastructure challenges:

- ECS tasks draining due to failing ALB health checks
- WebSocket connectivity issues behind the load balancer
- Docker architecture mismatches between development and production
- Terraform state conflicts when modifying security group rules

These debugging sessions improved my understanding of:

- ECS service deployments
- ALB target groups and health checks
- Docker multi-architecture builds
- Terraform infrastructure lifecycle
- CI/CD deployment pipelines

---

## Future Improvements

- Move the OIDC resources into a separate Terraform state, so `terraform destroy` doesn't remove them
- Manage the ECR repository in Terraform
- Right-size the ECS task memory (512 MB was too small for code-server)
- Add a Terraform plan pipeline for pull requests
- Restrict the GitHub Actions role from `AdministratorAccess` to least-privilege permissions
- Implement CloudWatch monitoring and alarms
- Configure ECS service autoscaling
- Deploy ECS tasks in private subnets
- Add AWS WAF in front of the ALB

---

## Deployment Status

This project was successfully deployed to AWS ECS Fargate behind an Application Load Balancer with HTTPS, using Route 53 and ACM. It was last deployed and verified on 23 November 2026.

The infrastructure has since been destroyed to avoid ongoing AWS charges, but the full Terraform configuration, CI/CD pipelines and documentation remain in this repository.
