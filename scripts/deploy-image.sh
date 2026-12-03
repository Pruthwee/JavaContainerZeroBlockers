#!/bin/bash
set -e
set -o pipefail

# deploy-image.sh - Deploys the ResortsLite container image to AWS EKS
# Run from the repository root: ./scripts/deploy-image.sh

PROJECT_NAME="ResortsLite"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')
NAMESPACE="$IMAGE_NAME"

echo "=============================================="
echo " ResortsLite - Deploy to AWS EKS"
echo "=============================================="
echo ""

# --- AWS EKS cluster configuration ---
echo "--- AWS EKS Cluster Configuration ---"
read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME

echo ""
echo "Configuring kubectl for EKS cluster: $CLUSTER_NAME in $AWS_REGION"
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to configure kubectl for EKS cluster."
    exit 1
fi

echo ""
echo "Verifying cluster connectivity..."
kubectl cluster-info || exit 1
echo "Cluster connection verified."

# --- Image URI ---
echo ""
read -p "Enter the full image URI (registry/repo:tag, e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:1.0.0): " IMAGE_URI
if [ -z "$IMAGE_URI" ]; then
    echo "ERROR: Image URI is required."
    exit 1
fi

# --- Environment variables ---
echo ""
echo "--- Environment Variables ---"
echo "Enter values for the application's environment variables."
echo "Press Enter to skip (the placeholder will remain and the app will use its default)."
echo ""

read -p "Enter value for APP_PORT (or press Enter to skip): " APP_PORT
read -p "Enter value for REDIS_HOST (or press Enter to skip): " REDIS_HOST
read -p "Enter value for REDIS_PORT (or press Enter to skip): " REDIS_PORT
read -p "Enter value for REDIS_SSL (or press Enter to skip): " REDIS_SSL
read -p "Enter value for CACHE_TTL (or press Enter to skip): " CACHE_TTL
read -p "Enter value for PAYMENT_API_URL (or press Enter to skip): " PAYMENT_API_URL
read -p "Enter value for INVENTORY_API_URL (or press Enter to skip): " INVENTORY_API_URL
read -p "Enter value for NOTIFICATION_API_URL (or press Enter to skip): " NOTIFICATION_API_URL
read -p "Enter value for REPORT_PATH (or press Enter to skip): " REPORT_PATH
read -p "Enter value for BACKUP_PATH (or press Enter to skip): " BACKUP_PATH

# --- Credentials (asked without echoing) ---
echo ""
echo "--- Credentials (entered values are not echoed) ---"
read -s -p "Enter REDIS_PASSWORD (or press Enter to skip): " REDIS_PASSWORD
echo ""

# --- Create Kubernetes Secret ---
echo ""
echo "--- Creating Kubernetes Secret ---"
SECRET_ARGS=""
if [ -n "$REDIS_PASSWORD" ]; then
    kubectl create secret generic "${NAMESPACE}-secrets" -n "$NAMESPACE" \
        --from-literal=redis-password="$REDIS_PASSWORD" \
        --dry-run=client -o yaml | kubectl apply -f -
    echo "Secret '${NAMESPACE}-secrets' created/updated with redis-password."
fi

# --- Replace placeholders in deployment.yaml ---
echo ""
echo "--- Updating deployment manifest placeholders ---"

# Create a working copy to modify
cp kubernetes/deployment.yaml "$JOB_WORK_DIR/deployment.yaml.tmp" 2>/dev/null || cp kubernetes/deployment.yaml /tmp/deployment.yaml.tmp

DEPLOY_FILE="/tmp/deployment.yaml.tmp"
cp kubernetes/deployment.yaml "$DEPLOY_FILE"

# Replace NAMESPACE placeholder
sed -i.bak 's|{{NAMESPACE}}|'$NAMESPACE'|g' "$DEPLOY_FILE"
rm -f "$DEPLOY_FILE.bak"

# Replace IMAGE_URI placeholder
sed -i.bak 's|{{IMAGE_URI}}|'$IMAGE_URI'|g' "$DEPLOY_FILE"
rm -f "$DEPLOY_FILE.bak"

# Replace environment variable placeholders (only if a value was provided)
replace_placeholder() {
    local placeholder="$1"
    local value="$2"
    if [ -n "$value" ]; then
        sed -i.bak 's|{{'"$placeholder"'}}|'"$value"'|g' "$DEPLOY_FILE"
        rm -f "$DEPLOY_FILE.bak"
    fi
}

replace_placeholder "APP_PORT" "$APP_PORT"
replace_placeholder "REDIS_HOST" "$REDIS_HOST"
replace_placeholder "REDIS_PORT" "$REDIS_PORT"
replace_placeholder "REDIS_SSL" "$REDIS_SSL"
replace_placeholder "CACHE_TTL" "$CACHE_TTL"
replace_placeholder "PAYMENT_API_URL" "$PAYMENT_API_URL"
replace_placeholder "INVENTORY_API_URL" "$INVENTORY_API_URL"
replace_placeholder "NOTIFICATION_API_URL" "$NOTIFICATION_API_URL"
replace_placeholder "REPORT_PATH" "$REPORT_PATH"
replace_placeholder "BACKUP_PATH" "$BACKUP_PATH"

# --- Apply manifests ---
echo ""
echo "--- Applying Kubernetes manifests ---"

echo "1/4: Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply namespace manifest."
    exit 1
fi

echo "2/4: Applying deployment..."
kubectl apply -f "$DEPLOY_FILE"
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply deployment manifest."
    echo ""
    echo "Rollback instructions:"
    echo "  kubectl rollout undo deployment/${NAMESPACE} -n ${NAMESPACE}"
    exit 1
fi

echo "3/4: Applying service..."
kubectl apply -f kubernetes/service.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply service manifest."
    exit 1
fi

echo "4/4: Applying ingress..."
kubectl apply -f kubernetes/ingress.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply ingress manifest."
    exit 1
fi

# --- Wait for rollout ---
echo ""
echo "--- Waiting for deployment rollout ---"
kubectl rollout status deployment/"$NAMESPACE" -n "$NAMESPACE"
if [ $? -ne 0 ]; then
    echo "ERROR: Deployment rollout failed."
    echo ""
    echo "Rollback instructions:"
    echo "  kubectl rollout undo deployment/${NAMESPACE} -n ${NAMESPACE}"
    echo "  kubectl describe pods -n ${NAMESPACE}"
    echo "  kubectl logs -n ${NAMESPACE} -l app=${NAMESPACE}"
    exit 1
fi
echo "Deployment rolled out successfully."

# --- Show resources ---
echo ""
echo "--- Deployed Resources ---"
kubectl get pods,svc,ingress -n "$NAMESPACE"

# --- Show application URL ---
echo ""
echo "=============================================="
echo " Deployment Complete!"
echo "=============================================="
echo ""
echo "Application URL: https://${NAMESPACE}.example.com"
echo ""
echo "To view logs: kubectl logs -n ${NAMESPACE} -l app=${NAMESPACE} --tail=100 -f"
echo "To rollback:  kubectl rollout undo deployment/${NAMESPACE} -n ${NAMESPACE}"
echo "To scale:     kubectl scale deployment/${NAMESPACE} --replicas=N -n ${NAMESPACE}"
echo ""

# Clean up temp file
rm -f "$DEPLOY_FILE"
