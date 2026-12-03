@echo off & setlocal enabledelayedexpansion
rem Build the application image and push it to AWS ECR or Docker Hub.
rem Run from the repository root: scripts\build-push.bat

set "PROJECT_NAME=ContainerWithOutBlk"
set "RAW_VALUE=!PROJECT_NAME!"
call :sanitize_name
set "IMAGE_NAME=!SANITIZED!"

echo === Build and push !IMAGE_NAME! ===

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo docker is not installed or not in PATH
  exit /b 1
)

echo Select the registry
echo   1. AWS ECR
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" goto ecr_details
if "!REGISTRY_CHOICE!"=="2" goto hub_details
echo Enter 1 or 2
exit /b 1

:ecr_details
where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo The AWS CLI is not installed or not in PATH
  exit /b 1
)
set /p AWS_REGION="Enter the AWS region, for example us-east-1: "
set /p AWS_ACCOUNT_ID="Enter the AWS account ID: "
set /p ECR_REPO="Enter the ECR repository name, or press Enter for the default: "
if "!ECR_REPO!"=="" set "ECR_REPO=!IMAGE_NAME!"
set "RAW_VALUE=!ECR_REPO!"
call :sanitize_name
set "ECR_REPO=!SANITIZED!"
if "!AWS_REGION!"=="" (
  echo The AWS region is required
  exit /b 1
)
if "!AWS_ACCOUNT_ID!"=="" (
  echo The AWS account ID is required
  exit /b 1
)
set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
set "REPO_PATH=!ECR_REPO!"
goto tag_prompt

:hub_details
set /p DOCKER_USERNAME="Enter the Docker Hub username: "
set /p DOCKER_PASSWORD="Enter the Docker Hub password or access token: "
set /p DOCKER_REPO="Enter the repository name, or press Enter for the default: "
if "!DOCKER_REPO!"=="" set "DOCKER_REPO=!IMAGE_NAME!"
set "RAW_VALUE=!DOCKER_REPO!"
call :sanitize_name
set "DOCKER_REPO=!SANITIZED!"
if "!DOCKER_USERNAME!"=="" (
  echo The Docker Hub username is required
  exit /b 1
)
if "!DOCKER_PASSWORD!"=="" (
  echo The Docker Hub password is required
  exit /b 1
)
set "RAW_VALUE=!DOCKER_USERNAME!"
call :sanitize_name
set "DOCKER_USERNAME=!SANITIZED!"
set "REGISTRY_URL=docker.io"
set "REPO_PATH=!DOCKER_USERNAME!/!DOCKER_REPO!"
goto tag_prompt

:tag_prompt
set /p IMAGE_TAG="Enter IMAGE_TAG, or press Enter for latest: "
set "RAW_VALUE=!IMAGE_TAG!"
call :sanitize_tag
set "IMAGE_TAG=!SANITIZED!"
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

set "FULL_IMAGE_NAME=!REGISTRY_URL!/!REPO_PATH!:!IMAGE_TAG!"

echo Building !FULL_IMAGE_NAME! ...
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)
echo Build finished.

if "!REGISTRY_CHOICE!"=="2" goto hub_login

echo Logging in to AWS ECR ...
aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)

echo Checking the ECR repository ...
aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
if !ERRORLEVEL! neq 0 (echo Creating ECR repository... & aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!)
if !ERRORLEVEL! neq 0 (echo ECR repository creation failed & exit /b 1)
goto push_image

:hub_login
echo Logging in to Docker Hub ...
echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)

:push_image
echo Pushing !FULL_IMAGE_NAME! ...
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)

echo Done. Image pushed !FULL_IMAGE_NAME!
echo Use this image URI with scripts\deploy-image.bat
endlocal
exit /b 0

:sanitize_name
rem Lower-case, runs of characters other than a-z and 0-9 become one hyphen, no hyphen at either end
set "TMP_OUT=%TEMP%\sanitize-name-%RANDOM%.txt"
powershell -NoProfile -Command "$v = $env:RAW_VALUE.ToLower(); $v = [regex]::Replace($v, '[^a-z0-9]+', '-'); $v = $v.Trim('-'); [System.IO.File]::WriteAllText($env:TMP_OUT, $v)"
set "SANITIZED="
set /p SANITIZED=<"!TMP_OUT!"
del "!TMP_OUT!" >nul 2>&1
exit /b 0

:sanitize_tag
rem Keep letters, digits, underscore, dot and hyphen, other runs become one hyphen, no leading dot or hyphen
set "TMP_OUT=%TEMP%\sanitize-tag-%RANDOM%.txt"
powershell -NoProfile -Command "$v = [regex]::Replace($env:RAW_VALUE, '[^A-Za-z0-9_.-]+', '-'); $v = $v.TrimStart('-','.').TrimEnd('-'); [System.IO.File]::WriteAllText($env:TMP_OUT, $v)"
set "SANITIZED="
set /p SANITIZED=<"!TMP_OUT!"
del "!TMP_OUT!" >nul 2>&1
exit /b 0
