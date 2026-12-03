#!/bin/bash
set -e

# build-push.sh - Builds and pushes the ResortsLite container image
# Supports two registries: AWS ECR and Docker Hub
# Run from the repository root: ./scripts/build-push.sh

PROJECT_NAME="ResortsLite"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=============================================="
echo " ResortsLite - Container Build & Push"
echo "=============================================="
echo ""
echo "Project name: $PROJECT_NAME"
echo "Image name:   $IMAGE_NAME"
echo ""
echo "Choose a target registry:"
echo "  1) AWS ECR (Elastic Container Registry)"
echo "  2) Docker Hub"
echo ""
read -p "Enter choice [1 or 2]: " REGISTRY_CHOICE

if [ "$REGISTRY_CHOICE" = "1" ]; then
    echo ""
    echo "--- AWS ECR Configuration ---"
    read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
    read -p "Enter AWS account ID (e.g. 123456789012): " AWS_ACCOUNT_ID
    read -p "Enter ECR repository name [default: $IMAGE_NAME]: " ECR_REPO
    ECR_REPO=${ECR_REPO:-$IMAGE_NAME}
    REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
    FULL_IMAGE_NAME="${REGISTRY_URL}/${ECR_REPO}"

    echo ""
    echo "--- AWS ECR Login ---"
    aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"
    if [ $? -ne 0 ]; then
        echo "ERROR: ECR login failed."
        exit 1
    fi
    echo "ECR login successful."

    echo ""
    echo "--- Creating ECR repository if needed ---"
    aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" >/dev/null 2>&1 || \
        aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"
    echo "ECR repository ready: $ECR_REPO"

elif [ "$REGISTRY_CHOICE" = "2" ]; then
    echo ""
    echo "--- Docker Hub Configuration ---"
    read -p "Enter Docker Hub username: " DOCKER_USERNAME
    read -s -p "Enter Docker Hub password (or access token): " DOCKER_PASSWORD
    echo ""
    FULL_IMAGE_NAME="${DOCKER_USERNAME}/${IMAGE_NAME}"

    echo ""
    echo "--- Docker Hub Login ---"
    echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
    if [ $? -ne 0 ]; then
        echo "ERROR: Docker Hub login failed."
        exit 1
    fi
    echo "Docker Hub login successful."

else
    echo "ERROR: Invalid choice. Please select 1 (AWS ECR) or 2 (Docker Hub)."
    exit 1
fi

echo ""
echo "--- Image Tag ---"
read -p "Enter image tag [default: latest]: " IMAGE_TAG
IMAGE_TAG=${IMAGE_TAG:-latest}

# Sanitize the tag: allow alphanumerics, dots, hyphens, underscores
IMAGE_TAG=$(echo "$IMAGE_TAG" | tr -cs 'a-z0-9._-' '-' | sed 's/^-*//;s/-*$//')
if [ -z "$IMAGE_TAG" ]; then
    IMAGE_TAG="latest"
fi

FULL_IMAGE="${FULL_IMAGE_NAME}:${IMAGE_TAG}"
echo ""
echo "=============================================="
echo " Building image: $FULL_IMAGE"
echo "=============================================="

echo ""
echo "--- Building Docker image ---"
docker build -f Dockerfile -t "$FULL_IMAGE" .
if [ $? -ne 0 ]; then
    echo "ERROR: Docker build failed."
    exit 1
fi
echo "Docker build completed successfully."

echo ""
echo "--- Pushing Docker image ---"
docker push "$FULL_IMAGE"
if [ $? -ne 0 ]; then
    echo "ERROR: Docker push failed."
    exit 1
fi
echo "Docker push completed successfully."

echo ""
echo "=============================================="
echo " Build & push complete!"
echo " Image: $FULL_IMAGE"
echo "=============================================="
