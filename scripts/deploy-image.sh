#!/bin/bash
# Deploy the pushed image to AWS EKS.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="java-contzeroblockers"
NAMESPACE="java-contzeroblockers"
DEPLOYMENT_FILE="kubernetes/deployment.yaml"

for tool in aws kubectl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "$tool is not installed"; exit 1; }
done

echo "=== Deploy $APP_NAME to AWS EKS ==="
read -r -p "Enter AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter EKS cluster name: " CLUSTER_NAME
read -r -p "Enter image URI (registry/repository:tag): " IMAGE_URI
if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "AWS region, cluster name and image URI are required"
  exit 1
fi

read -r -p "Enter value for REDIS_HOST (or press Enter to skip): " REDIS_HOST
read -r -p "Enter value for REDIS_PORT (or press Enter to skip): " REDIS_PORT
read -r -p "Enter value for REDIS_SSL (or press Enter to skip): " REDIS_SSL
read -r -p "Enter value for CACHE_TTL (or press Enter to skip): " CACHE_TTL
read -r -p "Enter value for PAYMENT_API_URL (or press Enter to skip): " PAYMENT_API_URL
read -r -s -p "Enter value for REDIS_PASSWORD (input is hidden, press Enter to leave it empty): " REDIS_PASSWORD
echo

# A skipped variable gets the default the application itself uses
REDIS_HOST=${REDIS_HOST:-localhost}
REDIS_PORT=${REDIS_PORT:-6379}
REDIS_SSL=${REDIS_SSL:-false}
CACHE_TTL=${CACHE_TTL:-1h}
PAYMENT_API_URL=${PAYMENT_API_URL:-http://payment-svc.internal:9090/payments/charge}

rollback_help() {
  echo "Deployment failed. To roll back"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl rollout status deployment/$APP_NAME -n $NAMESPACE"
  echo "To inspect"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
}

# Keep the template so the script can be run again; restore it on exit
TEMPLATE_COPY=$(mktemp)
cp "$DEPLOYMENT_FILE" "$TEMPLATE_COPY"
restore_template() {
  cp "$TEMPLATE_COPY" "$DEPLOYMENT_FILE"
  rm -f "$TEMPLATE_COPY" "$DEPLOYMENT_FILE.bak"
}
trap restore_template EXIT

echo "Configuring kubectl for cluster $CLUSTER_NAME ..."
aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME || { echo "Could not configure kubectl for the EKS cluster"; exit 1; }
kubectl cluster-info || exit 1

echo "Replacing placeholders in $DEPLOYMENT_FILE ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{REDIS_HOST}}|'"$REDIS_HOST"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{REDIS_PORT}}|'"$REDIS_PORT"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{REDIS_SSL}}|'"$REDIS_SSL"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{CACHE_TTL}}|'"$CACHE_TTL"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak
sed -i.bak 's|{{PAYMENT_API_URL}}|'"$PAYMENT_API_URL"'|g' $DEPLOYMENT_FILE && rm -f $DEPLOYMENT_FILE.bak

echo "Applying namespace ..."
kubectl apply -f kubernetes/namespace.yaml || { rollback_help; exit 1; }

echo "Creating secret $APP_NAME-secrets ..."
kubectl create secret generic java-contzeroblockers-secrets -n java-contzeroblockers --from-literal=REDIS_PASSWORD="$REDIS_PASSWORD" --dry-run=client -o yaml | kubectl apply -f - || { rollback_help; exit 1; }

echo "Applying deployment, service and ingress ..."
kubectl apply -f kubernetes/deployment.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/service.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { rollback_help; exit 1; }

echo "Waiting for the rollout ..."
kubectl rollout status deployment/java-contzeroblockers -n java-contzeroblockers --timeout=300s || { rollback_help; exit 1; }

echo "Deployment status"
kubectl get pods,svc,ingress -n java-contzeroblockers

ALB_HOST=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  ALB_HOST=$(kubectl get ingress java-contzeroblockers-ingress -n java-contzeroblockers -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  [ -n "$ALB_HOST" ] && break
  echo "Waiting for the load balancer address ($i/12) ..."
  sleep 10
done
if [ -n "$ALB_HOST" ]; then
  echo "Application URL: http://$ALB_HOST/ (health: http://$ALB_HOST/actuator/health)"
  echo "The rule matches the host java-contzeroblockers.example.com, so send that Host header or point your DNS name at $ALB_HOST"
else
  echo "The load balancer address is not ready yet. Check with: kubectl get ingress -n java-contzeroblockers"
fi

echo "To roll back later: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
