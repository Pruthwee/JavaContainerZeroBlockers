@echo off & setlocal enabledelayedexpansion

REM build-push.bat - Builds and pushes the ResortsLite container image
REM Supports two registries: AWS ECR and Docker Hub
REM Run from the repository root: scripts\build-push.bat

set "PROJECT_NAME=ResortsLite"

REM Sanitize image name: lowercase, replace non-alphanumeric runs with hyphen, trim hyphens
for /f "delims=" %%i in ('powershell -NoProfile -Command "(('ResortsLite'.ToLower() -replace '[^a-z0-9]+', '-')).Trim('-')"') do set "IMAGE_NAME=%%i"

echo ==============================================
echo  ResortsLite - Container Build ^& Push
echo ==============================================
echo.
echo Project name: %PROJECT_NAME%
echo Image name:   !IMAGE_NAME!
echo.
echo Choose a target registry:
echo   1) AWS ECR (Elastic Container Registry)
echo   2) Docker Hub
echo.
set /p REGISTRY_CHOICE="Enter choice [1 or 2]: "

if "!REGISTRY_CHOICE!"=="1" (
    echo.
    echo --- AWS ECR Configuration ---
    set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
    set /p AWS_ACCOUNT_ID="Enter AWS account ID (e.g. 123456789012): "
    set /p ECR_REPO_INPUT="Enter ECR repository name [default: !IMAGE_NAME!]: "
    if "!ECR_REPO_INPUT!"=="" (
        set "ECR_REPO=!IMAGE_NAME!"
    ) else (
        set "ECR_REPO=!ECR_REPO_INPUT!"
    )
    set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
    set "FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!"

    echo.
    echo --- AWS ECR Login ---
    call aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
    if !ERRORLEVEL! neq 0 (
        echo ERROR: ECR login failed.
        exit /b 1
    )
    echo ECR login successful.

    echo.
    echo --- Creating ECR repository if needed ---
    call aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Creating ECR repository...
        call aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
        if !ERRORLEVEL! neq 0 (
            echo ERROR: Failed to create ECR repository.
            exit /b 1
        )
    )
    echo ECR repository ready: !ECR_REPO!
) else if "!REGISTRY_CHOICE!"=="2" (
    echo.
    echo --- Docker Hub Configuration ---
    set /p DOCKER_USERNAME="Enter Docker Hub username: "
    set /p DOCKER_PASSWORD="Enter Docker Hub password (or access token): "
    set "FULL_IMAGE_NAME=!DOCKER_USERNAME!/!IMAGE_NAME!"

    echo.
    echo --- Docker Hub Login ---
    echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Docker Hub login failed.
        exit /b 1
    )
    echo Docker Hub login successful.
) else (
    echo ERROR: Invalid choice. Please select 1 (AWS ECR) or 2 (Docker Hub).
    exit /b 1
)

echo.
echo --- Image Tag ---
set /p IMAGE_TAG_INPUT="Enter image tag [default: latest]: "
if "!IMAGE_TAG_INPUT!"=="" (
    set "IMAGE_TAG=latest"
) else (
    set "IMAGE_TAG=!IMAGE_TAG_INPUT!"
)

REM Sanitize tag with PowerShell: keep alphanumerics, dots, hyphens, underscores
for /f "delims=" %%t in ('powershell -NoProfile -Command "(!IMAGE_TAG! -replace '[^a-zA-Z0-9._-]', '-')).Trim('-')"') do set "IMAGE_TAG=%%t"
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

set "FULL_IMAGE=!FULL_IMAGE_NAME!:!IMAGE_TAG!"

echo.
echo ==============================================
echo  Building image: !FULL_IMAGE!
echo ==============================================

echo.
echo --- Building Docker image ---
call docker build -f Dockerfile -t "!FULL_IMAGE!" .
if !ERRORLEVEL! neq 0 (
    echo ERROR: Docker build failed.
    exit /b 1
)
echo Docker build completed successfully.

echo.
echo --- Pushing Docker image ---
call docker push "!FULL_IMAGE!"
if !ERRORLEVEL! neq 0 (
    echo ERROR: Docker push failed.
    exit /b 1
)
echo Docker push completed successfully.

echo.
echo ==============================================
echo  Build ^& push complete!
echo  Image: !FULL_IMAGE!
echo ==============================================

endlocal
