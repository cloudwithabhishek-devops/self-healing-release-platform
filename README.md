# Self-Healing, Zero-Downtime Release Platform on AWS

A production-style release platform that ships a Java web app with **zero downtime** (blue/green behind an Application Load Balancer, with automatic rollback) and **heals its own servers**: CloudWatch alarms trigger EventBridge, then a Lambda function, then SSM Run Command, which fixes the problem and emails a report.

Built by hand in the AWS Console and CLI (no Terraform, on purpose) to learn each service properly. Free-tier sized (t3.micro).

![Architecture](docs/architecture.png)

## Results

| Test | What I broke | What fixed it | Time to recover |
|---|---|---|---|
| Tomcat down | `systemctl stop tomcat` | Alarm → EventBridge → Lambda → SSM restart | **~92 s** |
| Disk full | Filled `/` from 28% to 88% | Lambda cleanup: `FIXED: disk 88% -> 26%` | **~3 min** |
| High CPU | Two processes at 99% CPU | Alarm after 3 min; Lambda killed both, Tomcat untouched | **~5 min** (by design) |
| Bad release | Deployed a build made to fail `/health` | Smoke test on `:8081` failed; idle side cleaned up | **0 s** user impact |
| Good release | 1.0.1 → 1.0.3 through the pipeline | All gates passed; one listener switch | **0 s** downtime |

Most of the recovery time is detection (60-second metrics + alarm evaluation). The fixes themselves finish in 1–13 seconds.

## How it works

### 1. Infrastructure
- VPC `10.20.0.0/16` across two availability zones: public subnets (ALB, NAT gateway, Jenkins) and private subnets (app servers, no public IPs).
- Golden AMI (Amazon Linux 2023, Java 17, Tomcat 10.1, nginx, CloudWatch agent) + launch template with IMDSv2.
- Two Auto Scaling groups, **blue** and **green**, each with its own target group. At boot, every server reads `/shrp/release` from SSM Parameter Store and installs that WAR from S3, so servers rebuild themselves instead of being patched.
- ALB with two listeners: `:80` for users (live colour) and `:8081` for private smoke tests (idle colour).

### 2. CI/CD (Jenkins)
```
git push → GitHub webhook → shrp-build: mvn package → S3 releases/<version>-build-<n>/ROOT.war
                          → shrp-deploy-prod (RELEASE=<version>-build-<n>)
```

| Stage | What happens | On failure |
|---|---|---|
| Prepare idle colour | Set `/shrp/release`, point `:8081` at the idle target group, scale idle ASG to 1, wait for healthy, smoke-test `/health` + `/version` | Scale idle to 0, restore release pointer |
| Approve cutover | Jenkins `input`, 30-minute timeout | Clean up idle side |
| Cutover | `:80` → new colour, `:8081` → old colour | Automatic rollback |
| Bake (120 s) | `/health` every 10 s + `shrp-alb-5xx` / `shrp-target-5xx` alarms | Automatic rollback (listeners swapped back) |
| Finalize | Old colour scaled to 0 | – |

The script works out the live colour from where the `:80` listener points, so blue and green swap roles naturally after each release.

### 3. Self-healing
```
problem → CloudWatch agent (SHRP namespace, 60 s) → alarm → EventBridge rule
        → Lambda shrp-self-heal → SSM Run Command (AWS-RunShellScript) → fixed
                                → SNS "[SHRP] Self-healed: ..." email with the output
```

| Alarm | Condition | Fix |
|---|---|---|
| `shrp-tomcat-down` | Tomcat process count < 1 (1 min) | Restart Tomcat, verify, report |
| `shrp-disk-full` | Root disk ≥ 80% (1 min) | Remove temp fill files, old Tomcat logs, truncate `catalina.out`, vacuum journal, clean dnf cache |
| `shrp-high-cpu` | CPU ≥ 90% (3 of 3 min) | Kill runaway processes > 50% CPU; restart Tomcat cleanly if it's the Java process |

## Tech stack
Jenkins · GitHub webhooks · Maven · Java 17 · Tomcat 10.1 · nginx · Application Load Balancer · EC2 Auto Scaling · launch templates (user data) · S3 · SSM Parameter Store / Run Command / Session Manager · CloudWatch agent + alarms · EventBridge · Lambda (Python, boto3) · SNS · IAM least privilege

## Repository layout
```
app/                           Java web app (WAR) with /, /health and /version
Jenkinsfile                    CI: build, read version, upload WAR to S3
deploy/bluegreen.sh            prepare | cutover | verify | finalize | rollback
deploy/deploy-prod.Jenkinsfile CD: blue/green with approval and auto-rollback
docs/architecture.png          Architecture diagram
```

## Security
- App servers in private subnets with no public IPs. The app security group accepts port 80 only from the ALB security group.
- No SSH: shell access only through SSM Session Manager.
- `:8081` (test) and Jenkins `:8080` restricted to known IPs and GitHub's webhook ranges.
- Jenkins can scale only Auto Scaling groups tagged `Project=shrp`.
- The Lambda may run `ssm:SendCommand` only with `AWS-RunShellScript` and only on instances tagged `Name=shrp-app`.

## Lessons
- **Layer your checks:** the broken release briefly passed the ALB health check but failed the smoke test.
- **Never hand-patch servers in an Auto Scaling group;** make them rebuild themselves from the launch template.
- **Know which colour is live** before touching an ASG; scaling the live one to 0 would take the site down.
- **Missing data = not breaching** for error-count alarms.
- **Debug the chain link by link:** alarm → rule → Lambda logs → SSM command.

## Future improvements
Terraform · dev/UAT environments with artifact promotion · release picker · consistent `/health` failure for broken builds · listener-ARN-scoped IAM for Jenkins · faster detection (high-resolution metrics) · HTTPS with ACM + WAF · containers (ECS/EKS)
