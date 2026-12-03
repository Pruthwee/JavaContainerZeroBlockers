# ContainerWithOutBlk: deployment guide for AWS EKS

ContainerWithOutBlk (the Maven artifact `resortsLite`, version 1.0.0) is a Spring Boot 2.7.18 web application on Java 8. It is packaged as one executable JAR and listens on port 8080 (`server.port=${APP_PORT:8080}`). It keeps sessions and its booking cache in Redis. This guide covers the container, local use with Docker Compose, and deployment to AWS EKS. Every object uses the name `containerwithoutblk`.

## 1. Prerequisites and system requirements

- Docker 20.10 or later, to build the image and for Docker Compose v2.
- AWS CLI v2, configured with `aws configure` or SSO.
- kubectl, within one minor version of the cluster.
- eksctl, to create a cluster.
- An AWS account with an IAM user or role that has these permissions:
  - ECR: `ecr:GetAuthorizationToken`, `ecr:DescribeRepositories`, `ecr:CreateRepository`, `ecr:BatchCheckLayerAvailability`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage`.
  - EKS: `eks:DescribeCluster` and `eks:ListClusters`, and a mapping in the cluster (access entry or `aws-auth`) that lets the identity deploy to it.
  - To create a cluster with eksctl: CloudFormation, EC2, IAM and EKS permissions.
- Resources per pod: 250m CPU and 512Mi memory requested, 500m CPU and 1Gi limit. The JVM runs with `-Xmx512m -Xms256m`.
- An existing Redis, for example Amazon ElastiCache, reachable from the cluster. No Redis is included in these files.

## 2. Files

| File | Purpose |
|---|---|
| `Dockerfile` | Multi-stage build. Maven 3.8.6 on OpenJDK 8 builds the JAR. `amazoncorretto:8` runs it as a non-root user. |
| `.dockerignore` | Keeps the build output, git data, wrappers and IDE files out of the build context. |
| `docker-compose.yml` | The application only, for local use. |
| `kubernetes/*.yaml` | Namespace, Deployment, Service, Ingress. |
| `scripts/build-push.sh`, `.bat` | Build the image and push it to ECR or Docker Hub. |
| `scripts/deploy-image.sh`, `.bat` | Deploy the pushed image to EKS. |

## 3. Local setup with Docker Compose

Compose runs the application only. Redis is external, and the values come from the shell that runs compose. The password is never written in the file.

```bash
export REDIS_HOST=<your redis host>
export REDIS_PASSWORD=<your redis password>
# optional: REDIS_PORT (6379), REDIS_SSL (false), CACHE_TTL (1h), PAYMENT_API_URL
docker compose up --build
```

The application is then at http://localhost:8080. Named volumes `reports-data` and `backups-data` keep `/app/reports` and `/app/backups`, the paths the application reads from `REPORT_PATH` and `BACKUP_PATH`.

## 4. Build and push

Run both scripts from the repository root. They need Docker, and the AWS CLI for ECR.

```bash
./scripts/build-push.sh        # Linux and macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1 AWS ECR, 2 Docker Hub), then for that registry's details, then for `IMAGE_TAG` (empty means `latest`). It runs `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in and pushes. For ECR it logs in with `aws ecr get-login-password`, and creates the repository when it is missing. Names are lower-cased with each run of other characters turned into one hyphen.

The image URI to give the deploy script is printed at the end, for example `123456789012.dkr.ecr.us-east-1.amazonaws.com/containerwithoutblk:1.0.0`.

## 5. AWS EKS deployment

### 5.1 Cluster setup

Create a cluster when you have none:

```bash
eksctl create cluster --name containerwithoutblk-cluster --region us-east-1 \
  --nodegroup-name workers --node-type t3.medium --nodes 2 --nodes-min 2 --nodes-max 4
```

Install the AWS Load Balancer Controller, which the Ingress needs (an IAM OIDC provider, an IAM policy and service account, then the Helm chart `eks/aws-load-balancer-controller` in `kube-system`). Follow the AWS documentation for the current policy file. Install the Kubernetes metrics server if you want an HPA.

### 5.2 kubectl configuration

```bash
aws eks update-kubeconfig --region <region> --name <cluster>
kubectl cluster-info
```

### 5.3 Deploy

```bash
./scripts/deploy-image.sh      # Linux and macOS
scripts\deploy-image.bat       # Windows
```

The script asks for the AWS region, the cluster name and the image URI. It then asks for each variable (`REDIS_HOST`, `REDIS_PORT`, `REDIS_SSL`, `CACHE_TTL`, `PAYMENT_API_URL`), where Enter keeps the application's default, and for `REDIS_PASSWORD`, which it reads without echo. It then:

1. configures kubectl and checks it with `kubectl cluster-info`;
2. replaces the `{{...}}` placeholders in `kubernetes/deployment.yaml` (the `.sh` uses `sed -i.bak` and removes the `.bak` copy, the `.bat` uses PowerShell);
3. applies `namespace.yaml`;
4. creates the Secret `containerwithoutblk-secrets` with `kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`;
5. applies `deployment.yaml`, `service.yaml` and `ingress.yaml`;
6. waits with `kubectl rollout status deployment/containerwithoutblk -n containerwithoutblk`;
7. shows `kubectl get pods,svc,ingress -n containerwithoutblk` and the load balancer address.

The script edits `kubernetes/deployment.yaml` in place. Restore the placeholders from version control before the next run.

### 5.4 The manifests

- `namespace.yaml`: the namespace `containerwithoutblk`, with the label `name: containerwithoutblk`.
- `deployment.yaml`: 2 replicas of the container `containerwithoutblk`, image `"{{IMAGE_URI}}"`, port 8080. The environment holds the placeholders for the Redis host, port and SSL flag, the cache TTL and the payment API URL, and `REDIS_PASSWORD` from the key `redis-password` of the Secret `containerwithoutblk-secrets`. Requests are 250m CPU and 512Mi, limits are 500m CPU and 1Gi. `emptyDir` volumes back `/app/reports` and `/app/backups`, so their content is lost when a pod is replaced. The pod runs as user 1001. The liveness probe is `/actuator/health/liveness` and the readiness probe is `/actuator/health/readiness`, both on port 8080, with a start-up allowance for the Spring Boot start.
- `service.yaml`: `containerwithoutblk-service`, ClusterIP, port 80 to container port 8080.
- `ingress.yaml`: `containerwithoutblk-ingress`, with `kubernetes.io/ingress.class: alb` and `alb.ingress.kubernetes.io/scheme: internet-facing`. It routes the host `containerwithoutblk.example.com`, path `/`, to the service on port 80. The ALB health check path is `/actuator/health`.

The rule matches the host `containerwithoutblk.example.com`. Point a DNS record at the load balancer, or call it with `curl -H "Host: containerwithoutblk.example.com" http://<alb-address>/actuator/health`. Change the host in the Ingress for your own domain, and add an ACM certificate annotation for HTTPS.

### 5.5 Rollback after a failure

```bash
kubectl rollout undo deployment/containerwithoutblk -n containerwithoutblk
kubectl rollout history deployment/containerwithoutblk -n containerwithoutblk
```

## 6. Configuration and environment variables

| Variable | Use | Default |
|---|---|---|
| `APP_PORT` | HTTP port | 8080 |
| `REDIS_HOST` | Redis host for sessions and cache | localhost |
| `REDIS_PORT` | Redis port | 6379 |
| `REDIS_PASSWORD` | Redis password (credential, in a Secret) | empty |
| `REDIS_SSL` | TLS to Redis, use `true` for ElastiCache with encryption in transit | false |
| `CACHE_TTL` | Cache time to live | 1h |
| `PAYMENT_API_URL` | Payment service endpoint | `http://payment-svc.internal:9090/payments/charge` |
| `REPORT_PATH` | Report folder | /app/reports |
| `BACKUP_PATH` | Backup folder | /app/backups |
| `JAVA_OPTS` | JVM options | `-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0` |
| `TZ` | Time zone | UTC |

The datasource is the H2 in-memory database in `application.properties`. The application's inventory and notification endpoints and some URLs are set in the properties file or the source, not read from the environment. This work did not change them.

## 7. Security considerations and best practices

- The credential `REDIS_PASSWORD` lives in the Kubernetes Secret `containerwithoutblk-secrets`, never in a manifest or an image. Compose reads it from the shell. Consider AWS Secrets Manager with the Secrets Store CSI driver, or External Secrets, for rotation.
- The container runs as a non-root user (uid 1001), and nothing is installed in the runtime image.
- Push to a private ECR repository, and turn on image scanning on push.
- Use HTTPS on the ALB (ACM certificate) and Redis TLS (`REDIS_SSL=true`).
- Restrict the ALB and the Redis security groups. Use IAM roles for service accounts if the application later needs AWS APIs.
- Known issues in the application that this work did not change: the source holds hardcoded database credentials and hostnames, the dependencies include log4j-core 2.14.1 (CVE-2021-44228) and commons-collections 3.2.1, and the H2 console is enabled at `/h2-console`. Fix these before exposing the application to the internet, and do not expose `/h2-console`.

## 8. Java notes

- Build: Maven, one module, Java 8 (`java.version` 1.8), packaged as a Spring Boot JAR. The Dockerfile uses `mvn`, never the wrapper, and skips tests (`-DskipTests`).
- Runtime: `amazoncorretto:8`. The entrypoint runs `java $JAVA_OPTS -jar /app/app.jar`. Java 8 (8u191 and later) honours the container limits. With `-Xmx512m` set, the heap stays below the 1Gi limit.
- Health: the application already exposes Spring Boot Actuator at `/actuator/health`, with `/actuator/health/liveness` and `/actuator/health/readiness`. No health endpoint was added.
- The application keeps sessions and cache in Redis, so replicas can share state. Bookings are held in the in-memory H2 database of each pod, so they are not shared between replicas and are lost on restart.

## 9. Troubleshooting

### Pod failures
```bash
kubectl get pods -n containerwithoutblk
kubectl describe pod <pod> -n containerwithoutblk
kubectl logs <pod> -n containerwithoutblk --previous
```
- `ImagePullBackOff`: check the image URI and that the node role can read ECR (`AmazonEC2ContainerRegistryReadOnly`), and that the region matches.
- `CrashLoopBackOff`: read the logs. A wrong Redis host, port, password or TLS setting is the usual cause.
- `OOMKilled`: raise the memory limit and `-Xmx` together.
- Probe failures: the liveness probe allows 60 seconds of start-up. Raise `initialDelaySeconds` on a slow node.
- `Pending`: not enough CPU or memory on the nodes. Check `kubectl describe pod` for the scheduling event.

### Service issues
```bash
kubectl get svc,endpoints -n containerwithoutblk
kubectl port-forward svc/containerwithoutblk-service 8080:80 -n containerwithoutblk
```
Empty endpoints mean the pods are not ready or the selector `app: containerwithoutblk` does not match.

### Ingress problems
```bash
kubectl describe ingress containerwithoutblk-ingress -n containerwithoutblk
kubectl logs -n kube-system deployment/aws-load-balancer-controller
```
- No address: the AWS Load Balancer Controller is missing or lacks IAM permissions, or the subnets lack the tags `kubernetes.io/role/elb`.
- 503 or 404 from the ALB: check that the Host header matches the rule, and that the targets are healthy in the target group.

### EKS issues
- `Unauthorized` from kubectl: map the IAM identity in the cluster (access entries or `aws-auth`).
- `aws eks update-kubeconfig` fails: check the region, the cluster name and `aws sts get-caller-identity`.
- Nodes `NotReady`: check the node group status with `eksctl get nodegroup --cluster <cluster>`.

## 10. Scaling and management

```bash
kubectl scale deployment/containerwithoutblk --replicas=4 -n containerwithoutblk
kubectl autoscale deployment containerwithoutblk --cpu-percent=70 --min=2 --max=6 -n containerwithoutblk
kubectl get hpa -n containerwithoutblk
```
- HPA needs the metrics server. Pod requests (250m CPU) are the basis of the percentage.
- Add nodes with `eksctl scale nodegroup --cluster <cluster> --name workers --nodes 3`, or use the Cluster Autoscaler or Karpenter.
- Rolling update: set a new image with `kubectl set image deployment/containerwithoutblk containerwithoutblk=<new image URI> -n containerwithoutblk` and watch `kubectl rollout status`. The default strategy replaces pods gradually, and the readiness probe holds traffic until a pod is ready.
- Rollback: `kubectl rollout undo deployment/containerwithoutblk -n containerwithoutblk`, or `--to-revision=<n>`.
- Because bookings live in each pod's H2 database, scaling or restarting loses that data. Move the datasource to an external database before relying on more than one replica.
- Delete everything: `kubectl delete namespace containerwithoutblk`.
