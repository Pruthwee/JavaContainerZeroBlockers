@echo off & setlocal enabledelayedexpansion

REM deploy-image.bat - Deploys the ResortsLite container image to AWS EKS
REM Run from the repository root: scripts\deploy-image.bat

set "PROJECT_NAME=ResortsLite"

REM Sanitize namespace name
for /f "delims=" %%i in ('powershell -NoProfile -Command "(('ResortsLite'.ToLower() -replace '[^a-z0-9]+', '-')).Trim('-')"') do set "IMAGE_NAME=%%i"
set "NAMESPACE=!IMAGE_NAME!"

echo ==============================================
echo  ResortsLite - Deploy to AWS EKS
echo ==============================================
echo.

REM --- AWS EKS cluster configuration ---
echo --- AWS EKS Cluster Configuration ---
set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "

echo.
echo Configuring kubectl for EKS cluster: !CLUSTER_NAME! in !AWS_REGION!
call aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to configure kubectl for EKS cluster.
    exit /b 1
)

echo.
echo Verifying cluster connectivity...
call kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo ERROR: kubectl cluster-info failed. Cannot connect to cluster.
    exit /b 1
)
echo Cluster connection verified.

REM --- Image URI ---
echo.
set /p IMAGE_URI="Enter the full image URI (registry/repo:tag): "
if "!IMAGE_URI!"=="" (
    echo ERROR: Image URI is required.
    exit /b 1
)

REM --- Environment variables ---
echo.
echo --- Environment Variables ---
echo Enter values for the application's environment variables.
echo Press Enter to skip (the placeholder will remain and the app will use its default).
echo.

set /p APP_PORT="Enter value for APP_PORT (or press Enter to skip): "
set /p REDIS_HOST="Enter value for REDIS_HOST (or press Enter to skip): "
set /p REDIS_PORT="Enter value for REDIS_PORT (or press Enter to skip): "
set /p REDIS_SSL="Enter value for REDIS_SSL (or press Enter to skip): "
set /p CACHE_TTL="Enter value for CACHE_TTL (or press Enter to skip): "
set /p PAYMENT_API_URL="Enter value for PAYMENT_API_URL (or press Enter to skip): "
set /p INVENTORY_API_URL="Enter value for INVENTORY_API_URL (or press Enter to skip): "
set /p NOTIFICATION_API_URL="Enter value for NOTIFICATION_API_URL (or press Enter to skip): "
set /p REPORT_PATH="Enter value for REPORT_PATH (or press Enter to skip): "
set /p BACKUP_PATH="Enter value for BACKUP_PATH (or press Enter to skip): "

REM --- Credentials (asked without echoing) ---
echo.
echo --- Credentials (entered values are not echoed) ---
set /p REDIS_PASSWORD="Enter REDIS_PASSWORD (or press Enter to skip): "
echo.

REM --- Create Kubernetes Secret ---
echo.
echo --- Creating Kubernetes Secret ---
if not "!REDIS_PASSWORD!"=="" (
    call kubectl create secret generic "!NAMESPACE!-secrets" -n "!NAMESPACE!" --from-literal=redis-password="!REDIS_PASSWORD!" --dry-run=client -o yaml
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to create secret YAML.
        exit /b 1
    )
    call kubectl create secret generic "!NAMESPACE!-secrets" -n "!NAMESPACE!" --from-literal=redis-password="!REDIS_PASSWORD!" --dry-run=client -o yaml | kubectl apply -f -
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to apply secret.
        exit /b 1
    )
    echo Secret '!NAMESPACE!-secrets' created/updated with redis-password.
)

REM --- Replace placeholders in deployment.yaml using PowerShell ---
echo.
echo --- Updating deployment manifest placeholders ---

set "DEPLOY_FILE=%TEMP%\deployment_%RANDOM%.yaml"
copy /Y kubernetes\deployment.yaml "!DEPLOY_FILE!" >nul

REM Replace NAMESPACE
powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{NAMESPACE}}', '!NAMESPACE!' | Set-Content '!DEPLOY_FILE!'"

REM Replace IMAGE_URI
powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{IMAGE_URI}}', '!IMAGE_URI!' | Set-Content '!DEPLOY_FILE!'"

REM Replace environment variable placeholders (only if a value was provided)
if not "!APP_PORT!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{APP_PORT}}', '!APP_PORT!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!REDIS_HOST!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{REDIS_HOST}}', '!REDIS_HOST!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!REDIS_PORT!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{REDIS_PORT}}', '!REDIS_PORT!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!REDIS_SSL!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{REDIS_SSL}}', '!REDIS_SSL!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!CACHE_TTL!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{CACHE_TTL}}', '!CACHE_TTL!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!PAYMENT_API_URL!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{PAYMENT_API_URL}}', '!PAYMENT_API_URL!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!INVENTORY_API_URL!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{INVENTORY_API_URL}}', '!INVENTORY_API_URL!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!NOTIFICATION_API_URL!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{NOTIFICATION_API_URL}}', '!NOTIFICATION_API_URL!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!REPORT_PATH!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{REPORT_PATH}}', '!REPORT_PATH!' | Set-Content '!DEPLOY_FILE!'"
)
if not "!BACKUP_PATH!"=="" (
    powershell -NoProfile -Command "(Get-Content '!DEPLOY_FILE!') -replace '{{BACKUP_PATH}}', '!BACKUP_PATH!' | Set-Content '!DEPLOY_FILE!'"
)

REM --- Apply manifests ---
echo.
echo --- Applying Kubernetes manifests ---

echo 1/4: Applying namespace...
call kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply namespace manifest.
    exit /b 1
)

echo 2/4: Applying deployment...
call kubectl apply -f "!DEPLOY_FILE!"
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply deployment manifest.
    echo.
    echo Rollback instructions:
    echo   kubectl rollout undo deployment/!NAMESPACE! -n !NAMESPACE!
    del "!DEPLOY_FILE!" >nul 2>&1
    exit /b 1
)

echo 3/4: Applying service...
call kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply service manifest.
    del "!DEPLOY_FILE!" >nul 2>&1
    exit /b 1
)

echo 4/4: Applying ingress...
call kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply ingress manifest.
    del "!DEPLOY_FILE!" >nul 2>&1
    exit /b 1
)

REM --- Wait for rollout ---
echo.
echo --- Waiting for deployment rollout ---
call kubectl rollout status deployment/!NAMESPACE! -n !NAMESPACE!
if !ERRORLEVEL! neq 0 (
    echo ERROR: Deployment rollout failed.
    echo.
    echo Rollback instructions:
    echo   kubectl rollout undo deployment/!NAMESPACE! -n !NAMESPACE!
    echo   kubectl describe pods -n !NAMESPACE!
    echo   kubectl logs -n !NAMESPACE! -l app=!NAMESPACE!
    del "!DEPLOY_FILE!" >nul 2>&1
    exit /b 1
)
echo Deployment rolled out successfully.

REM --- Show resources ---
echo.
echo --- Deployed Resources ---
call kubectl get pods,svc,ingress -n !NAMESPACE!

REM --- Show application URL ---
echo.
echo ==============================================
echo  Deployment Complete!
echo ==============================================
echo.
echo Application URL: https://!NAMESPACE!.example.com
echo.
echo To view logs: kubectl logs -n !NAMESPACE! -l app=!NAMESPACE! --tail=100 -f
echo To rollback:  kubectl rollout undo deployment/!NAMESPACE! -n !NAMESPACE!
echo To scale:     kubectl scale deployment/!NAMESPACE! --replicas=N -n !NAMESPACE!
echo.

REM Clean up temp file
del "!DEPLOY_FILE!" >nul 2>&1

endlocal
