@echo off & setlocal enabledelayedexpansion
rem Deploy the pushed image to AWS EKS.
rem Run from the repository root: scripts\deploy-image.bat

set APP_NAME=java-contzeroblockers
set NAMESPACE=java-contzeroblockers
set DEPLOYMENT_FILE=kubernetes\deployment.yaml
set TEMPLATE_COPY=%TEMP%\java-contzeroblockers-deployment.tpl
set SECRET_FILE=%TEMP%\java-contzeroblockers-secret.txt

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo AWS CLI is not installed
  exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo kubectl is not installed
  exit /b 1
)

echo === Deploy !APP_NAME! to AWS EKS ===
set /p AWS_REGION="Enter AWS region (for example us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter image URI (registry/repository and tag): "
if "!AWS_REGION!"=="" (echo AWS region is required & exit /b 1)
if "!CLUSTER_NAME!"=="" (echo Cluster name is required & exit /b 1)
if "!IMAGE_URI!"=="" (echo Image URI is required & exit /b 1)

set REDIS_HOST=
set REDIS_PORT=
set REDIS_SSL=
set CACHE_TTL=
set PAYMENT_API_URL=
set /p REDIS_HOST="Enter value for REDIS_HOST (or press Enter to skip): "
set /p REDIS_PORT="Enter value for REDIS_PORT (or press Enter to skip): "
set /p REDIS_SSL="Enter value for REDIS_SSL (or press Enter to skip): "
set /p CACHE_TTL="Enter value for CACHE_TTL (or press Enter to skip): "
set /p PAYMENT_API_URL="Enter value for PAYMENT_API_URL (or press Enter to skip): "

rem A skipped variable gets the default the application itself uses
if "!REDIS_HOST!"=="" set REDIS_HOST=localhost
if "!REDIS_PORT!"=="" set REDIS_PORT=6379
if "!REDIS_SSL!"=="" set REDIS_SSL=false
if "!CACHE_TTL!"=="" set CACHE_TTL=1h
if "!PAYMENT_API_URL!"=="" set PAYMENT_API_URL=http://payment-svc.internal:9090/payments/charge

rem Read the credential without echo, through a short-lived temp file
powershell -NoProfile -Command "$s=Read-Host 'Enter value for REDIS_PASSWORD (input is hidden)' -AsSecureString; $b=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($s); Set-Content -Path $env:SECRET_FILE -Value ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b)) -NoNewline"
set REDIS_PASSWORD=
set /p REDIS_PASSWORD=<"!SECRET_FILE!"
del "!SECRET_FILE!" >nul 2>&1

echo Configuring kubectl for cluster !CLUSTER_NAME!
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
  echo Could not configure kubectl for the EKS cluster
  exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
  echo kubectl cannot reach the cluster
  exit /b 1
)

rem Keep the template so the script can be run again
copy /y "!DEPLOYMENT_FILE!" "!TEMPLATE_COPY!" >nul

echo Replacing placeholders in !DEPLOYMENT_FILE!
powershell -NoProfile -Command "$f=$env:DEPLOYMENT_FILE; $c=Get-Content -Raw $f; $c=$c.Replace('{{IMAGE_URI}}',$env:IMAGE_URI).Replace('{{NAMESPACE}}',$env:NAMESPACE).Replace('{{REDIS_HOST}}',$env:REDIS_HOST).Replace('{{REDIS_PORT}}',$env:REDIS_PORT).Replace('{{REDIS_SSL}}',$env:REDIS_SSL).Replace('{{CACHE_TTL}}',$env:CACHE_TTL).Replace('{{PAYMENT_API_URL}}',$env:PAYMENT_API_URL); [IO.File]::WriteAllText((Resolve-Path $f).Path,$c)"
if !ERRORLEVEL! neq 0 (
  echo Placeholder replacement failed
  goto :fail
)

echo Applying namespace
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 goto :fail

echo Creating secret !APP_NAME!-secrets
kubectl create secret generic java-contzeroblockers-secrets -n java-contzeroblockers "--from-literal=REDIS_PASSWORD=!REDIS_PASSWORD!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 goto :fail

echo Applying deployment, service and ingress
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 goto :fail
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 goto :fail
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 goto :fail

echo Waiting for the rollout
kubectl rollout status deployment/java-contzeroblockers -n java-contzeroblockers --timeout=300s
if !ERRORLEVEL! neq 0 goto :fail

echo Deployment status
kubectl get pods,svc,ingress -n java-contzeroblockers

set ALB_HOST=
set TRIES=0
:waitalb
set TMPF=%TEMP%\java-contzeroblockers-alb.txt
kubectl get ingress java-contzeroblockers-ingress -n java-contzeroblockers -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!TMPF!" 2>nul
set ALB_HOST=
set /p ALB_HOST=<"!TMPF!"
if not "!ALB_HOST!"=="" goto :albdone
set /a TRIES+=1
if !TRIES! geq 12 goto :albdone
echo Waiting for the load balancer address
timeout /t 10 /nobreak >nul
goto :waitalb

:albdone
del "!TMPF!" >nul 2>&1
if not "!ALB_HOST!"=="" (
  echo Application URL http://!ALB_HOST!/
  echo Health endpoint http://!ALB_HOST!/actuator/health
  echo The rule matches the host java-contzeroblockers.example.com, so send that Host header or point your DNS name at the address above
) else (
  echo The load balancer address is not ready yet. Check with kubectl get ingress -n java-contzeroblockers
)
echo To roll back later, run kubectl rollout undo deployment/java-contzeroblockers -n java-contzeroblockers
call :restore
endlocal
exit /b 0

:fail
echo Deployment failed. To roll back, run
echo   kubectl rollout undo deployment/java-contzeroblockers -n java-contzeroblockers
echo To inspect, run
echo   kubectl describe pods -n java-contzeroblockers
echo   kubectl logs deployment/java-contzeroblockers -n java-contzeroblockers
call :restore
exit /b 1

:restore
if exist "!TEMPLATE_COPY!" (
  copy /y "!TEMPLATE_COPY!" "!DEPLOYMENT_FILE!" >nul
  del "!TEMPLATE_COPY!" >nul 2>&1
)
exit /b 0
