# Read-only. Shows which tenant this subscription lives in and which regions
# the subscription's policies allow (Azure for Students limits you to 5).
# Usage: az login; ./scripts/find-allowed-regions.ps1
$ErrorActionPreference = 'Stop'

Write-Host "`n== Subscription ==" -ForegroundColor Cyan
az account show --query "{subscription:name, id:id, tenant:tenantId}" -o table

Write-Host "`n== Tenant (university domain = university tenant) ==" -ForegroundColor Cyan
$tid = az account show --query tenantId -o tsv
az rest --method get --url "https://management.azure.com/tenants?api-version=2022-12-01" `
  --query "value[?tenantId=='$tid'].{name:displayName, domain:defaultDomain}" -o table

Write-Host "`n== Region restrictions from policy ==" -ForegroundColor Cyan
$found = $false
$assignments = az policy assignment list --disable-scope-strict-match -o json | ConvertFrom-Json
foreach ($a in $assignments) {
  if (-not $a.parameters) { continue }
  foreach ($p in $a.parameters.PSObject.Properties) {
    if ($p.Name -match 'location|region') {
      $found = $true
      "{0}`n  {1}: {2}" -f $a.displayName, $p.Name, ($p.Value.value -join ', ')
    }
  }
}
if (-not $found) { "No region policy found: any region is allowed. Pick the one closest to you." }
