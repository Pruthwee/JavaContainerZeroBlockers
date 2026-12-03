#!/bin/bash
# Deploy the pushed image to AWS EKS with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="containerwithoutblk"
NAMESPACE="containerwithoutblk"

echo "=== Deploy $APP_NAME to AWS EKS ==="

for tool in aws kubectl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool is not installed or not in PATH"
    exit 1
  fi
done

if [ ! -f kubernetes/deployment.yaml ]; then
  echo "ERROR: run this script from the repository root, kubernetes/deployment.yaml was not found"
  exit 1
fi

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry, repository and tag): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "ERROR: the AWS region, the cluster name and the image URI are required"
  exit 1
fi

# Application configuration. A skipped value falls back to the application's own default.
read -r -p "Enter value for REDIS_HOST (or press Enter to skip): " REDIS_HOST
read -r -p "Enter value for REDIS_PORT (or press Enter to skip): " REDIS_PORT
read -r -p "Enter value for REDIS_SSL (or press Enter to skip): " REDIS_SSL
read -r -p "Enter value for CACHE_TTL (or press Enter to skip): " CACHE_TTL
read -r -p "Enter value for PAYMENT_API_URL (or press Enter to skip): " PAYMENT_API_URL

REDIS_HOST=${REDIS_HOST:-localhost}
REDIS_PORT=${REDIS_PORT:-6379}
REDIS_SSL=${REDIS_SSL:-false}
CACHE_TTL=${CACHE_TTL:-1h}
PAYMENT_API_URL=${PAYMENT_API_URL:-http://payment-svc.internal:9090/payments/charge}

# Credential, read without echo
read -r -s -p "Enter value for REDIS_PASSWORD (input hidden, or press Enter to skip): " REDIS_PASSWORD
echo

# Escape a value for the replacement part of a sed command with the pipe delimiter
escape_sed() {
  printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'
}

echo "Configuring kubectl for cluster $CLUSTER_NAME in $AWS_REGION ..."
if ! aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"; then
  echo "ERROR: aws eks update-kubeconfig failed. Check the AWS credentials, the region and the cluster name."
  exit 1
fi

kubectl cluster-info || exit 1

echo "Replacing the placeholders in kubernetes/deployment.yaml ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$(escape_sed "$IMAGE_URI")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$(escape_sed "$NAMESPACE")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{REDIS_HOST}}|'"$(escape_sed "$REDIS_HOST")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{REDIS_PORT}}|'"$(escape_sed "$REDIS_PORT")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{REDIS_SSL}}|'"$(escape_sed "$REDIS_SSL")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{CACHE_TTL}}|'"$(escape_sed "$CACHE_TTL")"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{PAYMENT_API_URL}}|'"$(escape_sed "$PAYMENT_API_URL")"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the namespace ..."
if ! kubectl apply -f kubernetes/namespace.yaml; then
  echo "ERROR: could not apply kubernetes/namespace.yaml"
  exit 1
fi

echo "Creating the Secret $APP_NAME-secrets ..."
if ! kubectl create secret generic "$APP_NAME-secrets" -n "$NAMESPACE" --from-literal=redis-password="$REDIS_PASSWORD" --dry-run=client -o yaml | kubectl apply -f -; then
  echo "ERROR: could not create the Secret $APP_NAME-secrets"
  exit 1
fi

echo "Applying the deployment, the service and the ingress ..."
for manifest in deployment service ingress; do
  if ! kubectl apply -f "kubernetes/$manifest.yaml"; then
    echo "ERROR: could not apply kubernetes/$manifest.yaml"
    exit 1
  fi
done

echo "Waiting for the rollout ..."
if ! kubectl rollout status "deployment/$APP_NAME" -n "$NAMESPACE" --timeout=300s; then
  echo "ERROR: the rollout did not finish."
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
  exit 1
fi

kubectl get pods,svc,ingress -n "$NAMESPACE"

echo "Waiting for the load balancer address ..."
INGRESS_HOST=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
  INGRESS_HOST=$(kubectl get ingress "$APP_NAME-ingress" -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  if [ -n "$INGRESS_HOST" ]; then
    break
  fi
  sleep 10
done

if [ -n "$INGRESS_HOST" ]; then
  echo "Application URL: http://$INGRESS_HOST/"
  echo "Health endpoint: http://$INGRESS_HOST/actuator/health"
else
  echo "The load balancer address is not ready yet. Check later with: kubectl get ingress -n $NAMESPACE"
  echo "The AWS Load Balancer Controller must be installed in the cluster."
fi

echo "To roll back this release: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
echo "Deployment finished."
