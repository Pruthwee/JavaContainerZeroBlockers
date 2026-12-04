#!/bin/bash
# Build the Docker image and push it to AWS ECR or Docker Hub.
# Run from the repository root: ./scripts/build-push.sh
set -e
set -o pipefail

PROJECT_NAME="Java-ContZeroBlockers"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=== Build and push: $IMAGE_NAME ==="
echo "Select the registry:"
echo "  1. AWS ECR"
echo "  2. Docker Hub"
read -r -p "Enter 1 or 2: " REGISTRY_CHOICE

if [ "$REGISTRY_CHOICE" = "1" ]; then
  command -v aws >/dev/null 2>&1 || { echo "AWS CLI is not installed"; exit 1; }
  read -r -p "Enter AWS region (for example us-east-1): " AWS_REGION
  read -r -p "Enter AWS account ID: " AWS_ACCOUNT_ID
  read -r -p "Enter ECR repository name (default $IMAGE_NAME): " ECR_REPO
  ECR_REPO=${ECR_REPO:-$IMAGE_NAME}
elif [ "$REGISTRY_CHOICE" = "2" ]; then
  read -r -p "Enter Docker Hub username: " DOCKER_USERNAME
  read -r -s -p "Enter Docker Hub password or token: " DOCKER_PASSWORD
  echo
else
  echo "Invalid choice: $REGISTRY_CHOICE"
  exit 1
fi

command -v docker >/dev/null 2>&1 || { echo "Docker is not installed"; exit 1; }

read -r -p "Enter IMAGE_TAG (press Enter for latest): " IMAGE_TAG
IMAGE_TAG=$(echo "$IMAGE_TAG" | tr -cs 'A-Za-z0-9._-' '-' | sed 's/^-*//;s/-*$//')
IMAGE_TAG=${IMAGE_TAG:-latest}

if [ "$REGISTRY_CHOICE" = "1" ]; then
  REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
  FULL_IMAGE_NAME="${REGISTRY_URL}/${ECR_REPO}:${IMAGE_TAG}"
else
  DOCKER_USER_LC=$(echo "$DOCKER_USERNAME" | tr '[:upper:]' '[:lower:]')
  FULL_IMAGE_NAME="${DOCKER_USER_LC}/${IMAGE_NAME}:${IMAGE_TAG}"
fi

echo "Building image $FULL_IMAGE_NAME ..."
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Build complete."

if [ "$REGISTRY_CHOICE" = "1" ]; then
  echo "Logging in to AWS ECR ..."
  aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY_URL
  echo "Checking ECR repository $ECR_REPO ..."
  aws ecr describe-repositories --repository-names $ECR_REPO --region $AWS_REGION >/dev/null 2>&1 || aws ecr create-repository --repository-name $ECR_REPO --region $AWS_REGION
else
  echo "Logging in to Docker Hub ..."
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
fi

echo "Pushing $FULL_IMAGE_NAME ..."
docker push "$FULL_IMAGE_NAME"
echo "Push complete."
echo "IMAGE_URI=$FULL_IMAGE_NAME"
