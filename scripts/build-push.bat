@echo off & setlocal enabledelayedexpansion
rem Build the Docker image and push it to AWS ECR or Docker Hub.
rem Run from the repository root: scripts\build-push.bat

set PROJECT_NAME=Java-ContZeroBlockers
set TMPF=%TEMP%\build-push-value.txt

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo Docker is not installed
  exit /b 1
)

set IMAGE_NAME=
powershell -NoProfile -Command "$n=$env:PROJECT_NAME.ToLower(); $n=[regex]::Replace($n,'[^a-z0-9]+','-').Trim('-'); Set-Content -Path $env:TMPF -Value $n -NoNewline"
if !ERRORLEVEL! neq 0 (
  echo Could not compute the image name
  exit /b 1
)
set /p IMAGE_NAME=<"!TMPF!"

echo === Build and push for !IMAGE_NAME! ===
echo Select the registry
echo   1. AWS ECR
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" (
  where aws >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo AWS CLI is not installed
    exit /b 1
  )
  set /p AWS_REGION="Enter AWS region (for example us-east-1): "
  set /p AWS_ACCOUNT_ID="Enter AWS account ID: "
  set /p ECR_REPO="Enter ECR repository name (press Enter for !IMAGE_NAME!): "
  if "!ECR_REPO!"=="" set ECR_REPO=!IMAGE_NAME!
) else if "!REGISTRY_CHOICE!"=="2" (
  set /p DOCKER_USERNAME="Enter Docker Hub username: "
  set /p DOCKER_PASSWORD="Enter Docker Hub password or token: "
) else (
  echo Invalid choice
  exit /b 1
)

set IMAGE_TAG=
set /p IMAGE_TAG="Enter IMAGE_TAG (press Enter for latest): "
set RAW_TAG=!IMAGE_TAG!
set IMAGE_TAG=
if not "!RAW_TAG!"=="" (
  powershell -NoProfile -Command "$t=[regex]::Replace($env:RAW_TAG,'[^A-Za-z0-9._-]+','-').Trim('-'); Set-Content -Path $env:TMPF -Value $t -NoNewline"
  if !ERRORLEVEL! neq 0 (
    echo Could not sanitize the tag
    exit /b 1
  )
  set /p IMAGE_TAG=<"!TMPF!"
)
if "!IMAGE_TAG!"=="" set IMAGE_TAG=latest

if "!REGISTRY_CHOICE!"=="1" (
  set REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com
  set FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!
) else (
  set DOCKER_USER_LC=!DOCKER_USERNAME!
  powershell -NoProfile -Command "Set-Content -Path $env:TMPF -Value $env:DOCKER_USERNAME.ToLower() -NoNewline"
  set /p DOCKER_USER_LC=<"!TMPF!"
  set FULL_IMAGE_NAME=!DOCKER_USER_LC!/!IMAGE_NAME!:!IMAGE_TAG!
)
del "!TMPF!" >nul 2>&1

echo Building image !FULL_IMAGE_NAME!
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)
echo Build complete

if "!REGISTRY_CHOICE!"=="1" (
  echo Logging in to AWS ECR
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (echo Creating ECR repository... & aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!)
) else (
  echo Logging in to Docker Hub
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)
)

echo Pushing !FULL_IMAGE_NAME!
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
echo Push complete
echo IMAGE_URI=!FULL_IMAGE_NAME!
endlocal
