# Java-ContZeroBlockers (ResortsLite) Deployment Guide for AWS EKS

Spring Boot 2.7.18 web application on Java 8, built with Maven (single module, executable JAR). Sessions and the booking cache use Redis; the database is H2 in memory. Every name below uses `java-contzeroblockers`.

## 1. Prerequisites and system requirements

- Docker 20.10 or newer (to build the image and for local runs)
- AWS CLI v2, configured with `aws configure` or SSO
- kubectl, within one minor version of the cluster
- eksctl (to create and manage the cluster)
- IAM permissions: `ecr:*` on the repository (GetAuthorizationToken, CreateRepository, DescribeRepositories, PutImage, InitiateLayerUpload, UploadLayerPart, CompleteLayerUpload, BatchCheckLayerAvailability), `eks:DescribeCluster`, and rights for eksctl (CloudFormation, EC2, IAM) when creating a cluster
- An EKS cluster with the AWS Load Balancer Controller installed (needed for the Ingress)
- A reachable Redis (for example Amazon ElastiCache) for sessions and cache
- Resources per pod: 250m CPU and 512Mi memory requested, 500m CPU and 1Gi limit

## 2. Local setup with Docker Compose

`docker-compose.yml` holds one service, `java-contzeroblockers`. Redis is not included: point the application at yours.

```bash
export REDIS_PASSWORD='your-redis-password'      # required, compose stops if it is not set
export REDIS_HOST=host.docker.internal           # optional, default localhost
docker compose up --build
```

The application listens on http://localhost:8080. Reports and backups are kept in the named volumes `reports` (/app/reports) and `backups` (/app/backups).

## 3. Build and push

Run both scripts from the repository root.

```bash
./scripts/build-push.sh        # Linux and macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1. AWS ECR, 2. Docker Hub), then only that registry's details, then `IMAGE_TAG` (empty means `latest`). It runs `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in, creates the ECR repository if it is missing, and pushes. At the end it prints `IMAGE_URI`, which `deploy-image` asks for.

## 4. Deploying to AWS EKS

### 4.1 Cluster setup

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodes 2 --node-type t3.medium
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
```

Install the AWS Load Balancer Controller (IAM OIDC provider, IAM policy, service account, then the `eks/aws-load-balancer-controller` Helm chart) as described in the AWS documentation. Without it the Ingress gets no address.

### 4.2 Deploy with the script

```bash
./scripts/deploy-image.sh      # Linux and macOS
scripts\deploy-image.bat       # Windows
```

The script asks for the AWS region, the cluster name and the image URI, then for REDIS_HOST, REDIS_PORT, REDIS_SSL, CACHE_TTL and PAYMENT_API_URL (Enter skips; the application's own default is used) and for REDIS_PASSWORD (hidden input). It then:

1. runs `aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME` and `kubectl cluster-info`;
2. replaces the `"{{...}}"` placeholders in `kubernetes/deployment.yaml` (and restores the template when it ends, so you can run it again);
3. applies `namespace.yaml`, creates the Secret `java-contzeroblockers-secrets`, then applies `deployment.yaml`, `service.yaml` and `ingress.yaml`;
4. waits with `kubectl rollout status deployment/java-contzeroblockers -n java-contzeroblockers`;
5. shows `kubectl get pods,svc,ingress -n java-contzeroblockers` and the application URL from the Ingress.

### 4.3 The manifests

- `kubernetes/namespace.yaml`: Namespace `java-contzeroblockers` with the label `name: java-contzeroblockers`.
- `kubernetes/deployment.yaml`: Deployment with 2 replicas and one container on port 8080. The image is `"{{IMAGE_URI}}"`. The variables REDIS_HOST, REDIS_PORT, REDIS_SSL, CACHE_TTL and PAYMENT_API_URL are `"{{...}}"` placeholders. REDIS_PASSWORD comes from the Secret `java-contzeroblockers-secrets`, key `REDIS_PASSWORD`. Requests are 250m CPU and 512Mi, limits 500m CPU and 1Gi. The liveness probe is an httpGet on `/actuator/health/liveness` (60 s initial delay, every 15 s) and the readiness probe on `/actuator/health/readiness` (40 s initial delay, every 10 s), which fits a Spring Boot start-up of 20 to 40 s.
- `kubernetes/service.yaml`: ClusterIP Service `java-contzeroblockers-service`, port 80 to container port 8080, selector `app: java-contzeroblockers`.
- `kubernetes/ingress.yaml`: Ingress `java-contzeroblockers-ingress` with the annotations `kubernetes.io/ingress.class: alb` and `alb.ingress.kubernetes.io/scheme: internet-facing` (plus `target-type: ip` and the ALB health-check path `/actuator/health`). The host is `java-contzeroblockers.example.com`, path `/` (Prefix), backend `java-contzeroblockers-service:80`. Change the host to your own DNS name.

### 4.4 Rollback on a failed deployment

```bash
kubectl rollout undo deployment/java-contzeroblockers -n java-contzeroblockers
kubectl rollout status deployment/java-contzeroblockers -n java-contzeroblockers
```

## 5. Configuration management

| Variable | Used for | Default | Where it comes from |
|---|---|---|---|
| APP_PORT | HTTP port (server.port) | 8080 | Dockerfile / compose |
| REDIS_HOST | Redis host | localhost | `{{REDIS_HOST}}` |
| REDIS_PORT | Redis port | 6379 | `{{REDIS_PORT}}` |
| REDIS_PASSWORD | Redis credential | empty | Secret `java-contzeroblockers-secrets` |
| REDIS_SSL | TLS to Redis (use true for ElastiCache with encryption in transit) | false | `{{REDIS_SSL}}` |
| CACHE_TTL | Cache time to live | 1h | `{{CACHE_TTL}}` |
| PAYMENT_API_URL | Payment service endpoint | http://payment-svc.internal:9090/payments/charge | `{{PAYMENT_API_URL}}` |
| REPORT_PATH, BACKUP_PATH | Report and backup folders | /app/reports, /app/backups | Dockerfile / compose volumes |

The image keeps `/app/reports` and `/app/backups` inside the container filesystem; data written there is lost when a pod restarts. Mount a volume if you need it to persist.

## 6. Security considerations and best practices

- The container runs as the non-root user `spring`.
- The Redis password is never written to a manifest or an image. It is passed at deploy time and stored in a Kubernetes Secret. Consider AWS Secrets Manager with the Secrets Store CSI driver, and enable EKS secrets encryption with KMS.
- Use IRSA (IAM roles for service accounts) instead of node-wide IAM permissions.
- Use ECR image scanning and keep the repository private.
- The `pom.xml` pins log4j-core 2.14.1 (CVE-2021-44228) and commons-collections 3.2.1. They were not changed here; fix them before exposing the application to the internet.
- The H2 console is enabled in `application.properties` (`/h2-console`). Do not expose it publicly.
- Terminate TLS on the ALB (add `alb.ingress.kubernetes.io/certificate-arn` and a `listen-ports` annotation).
- The application calls internal HTTP services (payment, inventory, notification); restrict traffic with NetworkPolicies.

## 7. Java notes

- Java 8, Spring Boot 2.7.18, Maven; the build uses `mvn`, not the wrapper. The build stage is `maven:3.8.6-openjdk-8-slim`, the runtime stage `amazoncorretto:8`.
- JVM options are set in `JAVA_OPTS` (`-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0`). `-Xmx512m` fits the 1Gi pod limit. Override `JAVA_OPTS` through the environment if you need more heap.
- Health endpoint: the application already has Spring Boot Actuator: `/actuator/health`, `/actuator/health/liveness` and `/actuator/health/readiness`. No endpoint was added. The Dockerfile has no HEALTHCHECK; Kubernetes probes do that job.
- Session state lives in Redis, so replicas can share sessions. The H2 database is in memory and separate in each pod, so booking data is not shared between replicas or kept after a restart.

## 8. Troubleshooting

### Pod failures
```bash
kubectl get pods -n java-contzeroblockers
kubectl describe pod <pod> -n java-contzeroblockers
kubectl logs <pod> -n java-contzeroblockers --previous
```
- `ImagePullBackOff`: the image URI is wrong or the node role lacks `AmazonEC2ContainerRegistryReadOnly`.
- `CrashLoopBackOff` or failed probes: check the logs for Redis connection errors (REDIS_HOST, REDIS_PORT, REDIS_PASSWORD, REDIS_SSL, security group between nodes and ElastiCache). Raise `initialDelaySeconds` if start-up is slow.
- `OOMKilled`: raise the memory limit and `-Xmx` together.

### Service issues
```bash
kubectl get endpoints java-contzeroblockers-service -n java-contzeroblockers
kubectl port-forward svc/java-contzeroblockers-service 8080:80 -n java-contzeroblockers
```
Empty endpoints mean the pods are not Ready or the selector `app: java-contzeroblockers` does not match.

### Ingress problems
```bash
kubectl describe ingress java-contzeroblockers-ingress -n java-contzeroblockers
kubectl logs -n kube-system deployment/aws-load-balancer-controller
```
- No ADDRESS: the AWS Load Balancer Controller is missing or lacks IAM permissions, or the subnets lack the tags `kubernetes.io/role/elb=1`.
- 404 or no match: the rule is for the host `java-contzeroblockers.example.com`; use that Host header or change the host.
- Unhealthy targets: check that `/actuator/health` answers 200.

### EKS issues
- `aws eks update-kubeconfig` fails or kubectl is unauthorized: check `aws sts get-caller-identity` and that your IAM identity is in the cluster's access entries or `aws-auth` ConfigMap.
- Pods stay Pending: check node capacity with `kubectl describe nodes`.

## 9. Scaling and management

```bash
kubectl scale deployment/java-contzeroblockers --replicas=4 -n java-contzeroblockers
kubectl autoscale deployment java-contzeroblockers --cpu-percent=70 --min=2 --max=6 -n java-contzeroblockers
kubectl get hpa -n java-contzeroblockers
```
The HPA needs metrics-server in the cluster. For node scaling use Cluster Autoscaler or Karpenter; `eksctl scale nodegroup --cluster my-cluster --name <nodegroup> --nodes 4` resizes a managed node group.

Rolling update with a new image:
```bash
kubectl set image deployment/java-contzeroblockers java-contzeroblockers=<new-image-uri> -n java-contzeroblockers
kubectl rollout status deployment/java-contzeroblockers -n java-contzeroblockers
```
Rollback:
```bash
kubectl rollout history deployment/java-contzeroblockers -n java-contzeroblockers
kubectl rollout undo deployment/java-contzeroblockers -n java-contzeroblockers
```
Clean up: `kubectl delete namespace java-contzeroblockers`.
