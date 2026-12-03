@echo off & setlocal enabledelayedexpansion
rem Deploy the pushed image to AWS EKS with kubectl.
rem Run from the repository root: scripts\deploy-image.bat

set "APP_NAME=containerwithoutblk"
set "NAMESPACE=containerwithoutblk"

echo === Deploy !APP_NAME! to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo The AWS CLI is not installed or not in PATH
  exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo kubectl is not installed or not in PATH
  exit /b 1
)
if not exist kubernetes\deployment.yaml (
  echo Run this script from the repository root, kubernetes\deployment.yaml was not found
  exit /b 1
)

set /p AWS_REGION="Enter the AWS region, for example us-east-1: "
set /p CLUSTER_NAME="Enter the EKS cluster name: "
set /p IMAGE_URI="Enter the image URI, registry and repository and tag: "

if "!AWS_REGION!"=="" (
  echo The AWS region is required
  exit /b 1
)
if "!CLUSTER_NAME!"=="" (
  echo The cluster name is required
  exit /b 1
)
if "!IMAGE_URI!"=="" (
  echo The image URI is required
  exit /b 1
)

rem Application configuration. A skipped value falls back to the application default.
set /p REDIS_HOST="Enter value for REDIS_HOST (or press Enter to skip): "
set /p REDIS_PORT="Enter value for REDIS_PORT (or press Enter to skip): "
set /p REDIS_SSL="Enter value for REDIS_SSL (or press Enter to skip): "
set /p CACHE_TTL="Enter value for CACHE_TTL (or press Enter to skip): "
set /p PAYMENT_API_URL="Enter value for PAYMENT_API_URL (or press Enter to skip): "

if "!REDIS_HOST!"=="" set "REDIS_HOST=localhost"
if "!REDIS_PORT!"=="" set "REDIS_PORT=6379"
if "!REDIS_SSL!"=="" set "REDIS_SSL=false"
if "!CACHE_TTL!"=="" set "CACHE_TTL=1h"
if "!PAYMENT_API_URL!"=="" set "PAYMENT_API_URL=http://payment-svc.internal:9090/payments/charge"

rem Credential, read without echo through PowerShell
set "SECRET_FILE=%TEMP%\redis-password-%RANDOM%.txt"
powershell -NoProfile -Command "$s = Read-Host 'Enter value for REDIS_PASSWORD (input hidden, or press Enter to skip)' -AsSecureString; $p = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)); [System.IO.File]::WriteAllText($env:SECRET_FILE, $p)"
set "REDIS_PASSWORD="
set /p REDIS_PASSWORD=<"!SECRET_FILE!"
del "!SECRET_FILE!" >nul 2>&1

echo Configuring kubectl for cluster !CLUSTER_NAME! in !AWS_REGION! ...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
  echo aws eks update-kubeconfig failed, check the AWS credentials and the cluster name
  exit /b 1
)

kubectl cluster-info
if !ERRORLEVEL! neq 0 exit /b 1

echo Replacing the placeholders in kubernetes\deployment.yaml ...
call :replace_placeholder IMAGE_URI "!IMAGE_URI!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder NAMESPACE "!NAMESPACE!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder REDIS_HOST "!REDIS_HOST!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder REDIS_PORT "!REDIS_PORT!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder REDIS_SSL "!REDIS_SSL!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder CACHE_TTL "!CACHE_TTL!"
if !ERRORLEVEL! neq 0 exit /b 1
call :replace_placeholder PAYMENT_API_URL "!PAYMENT_API_URL!"
if !ERRORLEVEL! neq 0 exit /b 1

echo Applying the namespace ...
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (
  echo Could not apply kubernetes\namespace.yaml
  exit /b 1
)

echo Creating the Secret !APP_NAME!-secrets ...
kubectl create secret generic !APP_NAME!-secrets -n !NAMESPACE! "--from-literal=redis-password=!REDIS_PASSWORD!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (
  echo Could not create the Secret !APP_NAME!-secrets
  exit /b 1
)

echo Applying the deployment, the service and the ingress ...
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (
  echo Could not apply kubernetes\deployment.yaml
  exit /b 1
)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
  echo Could not apply kubernetes\service.yaml
  exit /b 1
)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
  echo Could not apply kubernetes\ingress.yaml
  exit /b 1
)

echo Waiting for the rollout ...
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 (
  echo The rollout did not finish. Rollback instructions follow.
  echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
  echo   kubectl describe pods -n !NAMESPACE!
  echo   kubectl logs deployment/!APP_NAME! -n !NAMESPACE!
  exit /b 1
)

kubectl get pods,svc,ingress -n !NAMESPACE!

echo Waiting for the load balancer address ...
set "INGRESS_HOST="
set "HOST_FILE=%TEMP%\ingress-host-%RANDOM%.txt"
set TRIES=0

:wait_ingress
kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o "jsonpath={.status.loadBalancer.ingress[0].hostname}" > "!HOST_FILE!" 2>nul
set "INGRESS_HOST="
set /p INGRESS_HOST=<"!HOST_FILE!"
if not "!INGRESS_HOST!"=="" goto ingress_ready
set /a TRIES+=1
if !TRIES! geq 12 goto ingress_pending
timeout /t 10 /nobreak >nul
goto wait_ingress

:ingress_ready
del "!HOST_FILE!" >nul 2>&1
echo Application URL
echo   http://!INGRESS_HOST!/
echo Health endpoint
echo   http://!INGRESS_HOST!/actuator/health
goto finished

:ingress_pending
del "!HOST_FILE!" >nul 2>&1
echo The load balancer address is not ready yet. Check later with kubectl get ingress -n !NAMESPACE!
echo The AWS Load Balancer Controller must be installed in the cluster.

:finished
echo To roll back this release, run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo Deployment finished.
endlocal
exit /b 0

:replace_placeholder
rem %1 is the placeholder name, %2 is the value
set "PH_NAME=%~1"
set "PH_VALUE=%~2"
powershell -NoProfile -Command "$f = 'kubernetes\deployment.yaml'; $t = [System.IO.File]::ReadAllText($f); $t = $t.Replace('{{' + $env:PH_NAME + '}}', $env:PH_VALUE); [System.IO.File]::WriteAllText($f, $t)"
if !ERRORLEVEL! neq 0 (
  echo Could not replace the placeholder !PH_NAME!
  exit /b 1
)
exit /b 0
