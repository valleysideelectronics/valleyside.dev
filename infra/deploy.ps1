<#
valleyside.dev AWS hosting: one script, one step at a time. Run from a session/folder where the aws CLI is allowed,
after `aws sso login --sso-session valleyside`. Never prints credentials. Region is always us-east-1.
DNS is NOT touched by this script; the cutover is done at Namecheap (nameservers stay at Namecheap BasicDNS).

  .\deploy.ps1 -Step account  -MgmtProfile <management-account profile>   # create member account valleyside-web + CLI profile "valleyside-web"
  .\deploy.ps1 -Step cert                                                  # request ACM cert, print the validation CNAME(s)
  .\deploy.ps1 -Step certstatus                                            # show cert status + validation CNAME(s) again
  .\deploy.ps1 -Step stack                                                 # phase 1: stack without aliases
  .\deploy.ps1 -Step upload                                                # upload the same file set the GitHub workflow publishes
  .\deploy.ps1 -Step outputs                                               # bucket, distribution, role ARN, domain
  .\deploy.ps1 -Step stack -CertificateArn <arn>                           # phase 2, only once the cert is ISSUED: attaches aliases
  bash ./test-site.sh <dxxxx.cloudfront.net>                               # checks every path, content types, 404, headers
#>
param(
  [Parameter(Mandatory)][ValidateSet('account','cert','certstatus','stack','upload','outputs')][string]$Step,
  [string]$AwsProfile = 'valleyside-web',
  [string]$MgmtProfile = '',
  [string]$CertificateArn = '',
  [string]$StackName = 'valleyside-dev-site',
  [string]$AccountEmail = 'valleysideelectronics+web@gmail.com',
  [string]$AccountName = 'valleyside-web',
  [string]$SsoUserName = 'austin',
  [string]$PermissionSetName = 'AdministratorAccess'
)
$ErrorActionPreference = 'Stop'
$Region = 'us-east-1'
$Repo = Split-Path -Parent $PSScriptRoot
$Template = Join-Path $PSScriptRoot 'site.yaml'
$CertArnFile = Join-Path $PSScriptRoot '.cert-arn'   # gitignored by infra/.gitignore

function Out-StackOutput([string]$key) {
  aws cloudformation describe-stacks --stack-name $StackName --profile $AwsProfile --region $Region `
    --query "Stacks[0].Outputs[?OutputKey=='$key'].OutputValue" --output text
}

switch ($Step) {
  'account' {
    if (-not $MgmtProfile) { throw 'Pass -MgmtProfile (the management-account SSO profile).' }
    $existing = aws organizations list-accounts --profile $MgmtProfile --query "Accounts[?Name=='$AccountName'].Id" --output text
    if ($existing -and $existing -ne 'None') { $acct = $existing; Write-Host "Account exists: ...$($acct.Substring($acct.Length-4))" }
    else {
      $req = aws organizations create-account --email $AccountEmail --account-name $AccountName --profile $MgmtProfile `
        --query 'CreateAccountStatus.Id' --output text
      do {
        Start-Sleep -Seconds 10
        $st = aws organizations describe-create-account-status --create-account-request-id $req --profile $MgmtProfile `
          --query 'CreateAccountStatus.[State,AccountId,FailureReason]' --output text
        Write-Host "create-account: $(($st -split '\s+')[0])"
      } while ($st -like 'IN_PROGRESS*')
      if ($st -notlike 'SUCCEEDED*') { throw "create-account failed: $st" }
      $acct = ($st -split '\s+')[1]
    }
    # CLI profile: OrganizationAccountAccessRole, sourced from the management SSO profile.
    aws configure set role_arn "arn:aws:iam::${acct}:role/OrganizationAccountAccessRole" --profile $AwsProfile
    aws configure set source_profile $MgmtProfile --profile $AwsProfile
    aws configure set region $Region --profile $AwsProfile
    # Identity Center: give the owner's user the admin permission set on the new account (portal access).
    $inst = aws sso-admin list-instances --profile $MgmtProfile --query 'Instances[0].[InstanceArn,IdentityStoreId]' --output text
    $instArn, $storeId = $inst -split '\s+'
    $psArn = (aws sso-admin list-permission-sets --instance-arn $instArn --profile $MgmtProfile --query 'PermissionSets' --output text) -split '\s+' |
      Where-Object { (aws sso-admin describe-permission-set --instance-arn $instArn --permission-set-arn $_ --profile $MgmtProfile --query 'PermissionSet.Name' --output text) -eq $PermissionSetName } |
      Select-Object -First 1
    $userId = aws identitystore list-users --identity-store-id $storeId --profile $MgmtProfile `
      --filters "AttributePath=UserName,AttributeValue=$SsoUserName" --query 'Users[0].UserId' --output text
    if ($psArn -and $userId -and $userId -ne 'None') {
      aws sso-admin create-account-assignment --instance-arn $instArn --target-id $acct --target-type AWS_ACCOUNT `
        --permission-set-arn $psArn --principal-type USER --principal-id $userId --profile $MgmtProfile --query 'AccountAssignmentCreationStatus.Status' --output text
    } else { Write-Warning "Skipped Identity Center assignment (permission set '$PermissionSetName' or user '$SsoUserName' not found)." }
    aws sts get-caller-identity --profile $AwsProfile --query 'Account' --output text | ForEach-Object { Write-Host "Profile $AwsProfile works: account ...$($_.Substring($_.Length-4))" }
  }
  'cert' {
    # Reuse a pending or issued cert; a FAILED one can't be retried, so a new request is made.
    # CAA: www must NOT be a CNAME to *.github.io when requesting (GitHub's CAA excludes Amazon -> CAA_ERROR).
    $ErrorActionPreference = 'Continue'   # PS 5.1 turns any aws stderr line into a terminating error
    $arn = aws acm list-certificates --profile $AwsProfile --region $Region --certificate-statuses PENDING_VALIDATION ISSUED `
      --query "CertificateSummaryList[?DomainName=='valleyside.dev'].CertificateArn | [0]" --output text
    if (-not $arn -or $arn -eq 'None') {
      $arn = aws acm request-certificate --domain-name valleyside.dev --subject-alternative-names www.valleyside.dev `
        --validation-method DNS --idempotency-token "vsd$(Get-Date -Format yyyyMMddHHmm)" --profile $AwsProfile --region $Region --query CertificateArn --output text
      if ($LASTEXITCODE -ne 0 -or -not $arn) { throw 'request-certificate failed' }
      Start-Sleep -Seconds 15   # validation records take a few seconds to appear
    }
    Set-Content -Path $CertArnFile -Value $arn -Encoding ascii
    & $PSCommandPath -Step certstatus -AwsProfile $AwsProfile
  }
  'certstatus' {
    $arn = (Get-Content $CertArnFile -Raw).Trim()
    Write-Host "Cert: $arn"
    aws acm describe-certificate --certificate-arn $arn --profile $AwsProfile --region $Region `
      --query 'Certificate.{Status:Status,Records:DomainValidationOptions[].{Domain:DomainName,Status:ValidationStatus,Name:ResourceRecord.Name,Type:ResourceRecord.Type,Value:ResourceRecord.Value}}' --output json
  }
  'stack' {
    $params = @("CertificateArn=$CertificateArn")
    aws cloudformation deploy --stack-name $StackName --template-file $Template --profile $AwsProfile --region $Region `
      --capabilities CAPABILITY_NAMED_IAM --no-fail-on-empty-changeset --parameter-overrides $params
    & $PSCommandPath -Step outputs -AwsProfile $AwsProfile -StackName $StackName
  }
  'upload' {
    # Same file set as .github/workflows/deploy-aws.yml: tracked files minus infra/, .github/, drafts/, README.md,
    # build.py, CNAME, .nojekyll, dotfiles. Content types match what GitHub Pages serves today.
    $bucket = Out-StackOutput 'BucketName'
    $types = @{ '.html'='text/html; charset=utf-8'; '.css'='text/css; charset=utf-8'; '.png'='image/png'; '.jpg'='image/jpeg';
                '.svg'='image/svg+xml'; '.ico'='image/vnd.microsoft.icon'; '.woff2'='font/woff2';
                '.webmanifest'='application/manifest+json; charset=utf-8'; '.txt'='text/plain; charset=utf-8' }
    Push-Location $Repo
    try {
      $files = git ls-files | Where-Object { $_ -notmatch '^(infra/|\.github/|drafts/|README\.md$|build\.py$|CNAME$|\.nojekyll$)' -and $_ -notmatch '(^|/)\.' }
      foreach ($f in $files) {
        $ext = [IO.Path]::GetExtension($f).ToLower()
        $ct = $types[$ext]; if (-not $ct) { throw "No content type for $f" }
        # Same Cache-Control as the workflow: HTML revalidates, css/svg/ico/manifest 1 day, everything else 30 days.
        $cc = if ($ext -eq '.html') { 'no-cache' } elseif ($ext -in '.css','.svg','.ico','.webmanifest') { 'public, max-age=86400' } else { 'public, max-age=2592000' }
        aws s3 cp $f "s3://$bucket/$f" --content-type $ct --cache-control $cc --profile $AwsProfile --region $Region --only-show-errors
      }
      Write-Host "Uploaded $($files.Count) files to $bucket"
      $dist = Out-StackOutput 'DistributionId'
      aws cloudfront create-invalidation --distribution-id $dist --paths '/*' --profile $AwsProfile --query 'Invalidation.Status' --output text
    } finally { Pop-Location }
  }
  'outputs' {
    aws cloudformation describe-stacks --stack-name $StackName --profile $AwsProfile --region $Region --query 'Stacks[0].Outputs' --output table
  }
}
