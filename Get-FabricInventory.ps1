<#
.SYNOPSIS
    Retrieves Microsoft Fabric workspace inventory including items and permissions.

.DESCRIPTION
    Uses Fabric REST APIs (Admin and Workspace APIs) to collect:
    - All workspaces (via Admin API)
    - Items in each workspace (Lakehouses, Warehouses, Semantic Models, Reports, etc.)
    - Role assignments (Admin, Member, Contributor, Viewer)
    Exports the collected data to a JSON file for report generation.

.PARAMETER OutputPath
    Path for the output JSON file. Defaults to .\FabricInventory.json

.PARAMETER TenantId
    Azure AD tenant ID. If omitted, uses the current Az context.

.PARAMETER UseAdminApi
    If set, uses the Admin API to list ALL workspaces in the tenant.
    Requires Fabric Admin role. If not set, lists only workspaces the caller can access.

.EXAMPLE
    .\Get-FabricInventory.ps1 -UseAdminApi
    .\Get-FabricInventory.ps1 -OutputPath "C:\Reports\inventory.json"
#>

[CmdletBinding()]
param(
    [string]$OutputPath = ".\FabricInventory.json",
    [string]$TenantId,
    [switch]$UseAdminApi
)

$ErrorActionPreference = "Stop"

#region Authentication
function Get-FabricAccessToken {
    <#
    .SYNOPSIS
        Gets an access token for the Fabric API using Az PowerShell module.
    #>
    param([string]$TenantId)

    # Ensure Az module is available
    if (-not (Get-Module -ListAvailable -Name Az.Accounts)) {
        Write-Error "Az.Accounts module is required. Install with: Install-Module Az.Accounts -Scope CurrentUser"
        return $null
    }

    Import-Module Az.Accounts -ErrorAction Stop

    # Check if already connected
    $context = Get-AzContext
    if (-not $context) {
        Write-Host "No active Azure session. Launching sign-in..." -ForegroundColor Yellow
        if ($TenantId) {
            $loginResult = Connect-AzAccount -TenantId $TenantId
        } else {
            $loginResult = Connect-AzAccount
        }
        if (-not $loginResult) {
            Write-Error "Sign-in was cancelled or failed."
            return $null
        }
        $context = Get-AzContext
    }

    if (-not $context) {
        Write-Error "Failed to authenticate to Azure."
        return $null
    }

    Write-Host "Authenticated as: $($context.Account.Id)" -ForegroundColor Green
    Write-Host "Tenant: $($context.Tenant.Id)" -ForegroundColor Green

    # Get access token for Fabric API
    $tokenResponse = Get-AzAccessToken -ResourceUrl "https://api.fabric.microsoft.com" -ErrorAction Stop
    # Handle both old (string) and new (SecureString) Az.Accounts versions
    if ($tokenResponse.Token -is [System.Security.SecureString]) {
        $token = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($tokenResponse.Token)
        )
    } else {
        $token = $tokenResponse.Token
    }
    return $token
}

function Get-PowerBIAccessToken {
    <#
    .SYNOPSIS
        Gets an access token for the Power BI REST API.
    #>
    $tokenResponse = Get-AzAccessToken -ResourceUrl "https://analysis.windows.net/powerbi/api" -ErrorAction Stop
    if ($tokenResponse.Token -is [System.Security.SecureString]) {
        $token = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
            [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($tokenResponse.Token)
        )
    } else {
        $token = $tokenResponse.Token
    }
    return $token
}
#endregion

#region API Helpers
$script:FabricBaseUrl = "https://api.fabric.microsoft.com/v1"

function Invoke-FabricApi {
    <#
    .SYNOPSIS
        Calls a Fabric REST API endpoint with retry logic and pagination support.
    #>
    param(
        [string]$Url,
        [string]$Token,
        [string]$Method = "GET",
        [object]$Body,
        [switch]$Paginate
    )

    $headers = @{
        "Authorization" = "Bearer $Token"
        "Content-Type"  = "application/json"
    }

    $allItems = @()
    $continuationUrl = $Url
    $maxRetries = 3

    do {
        $response = $null
        for ($retry = 0; $retry -lt $maxRetries; $retry++) {
            try {
                $params = @{
                    Uri     = $continuationUrl
                    Method  = $Method
                    Headers = $headers
                }

                if ($Body) {
                    $params.Body = ($Body | ConvertTo-Json -Depth 10)
                }

                $response = Invoke-RestMethod @params -ErrorAction Stop
                break
            }
            catch {
                $statusCode = $_.Exception.Response.StatusCode.value__
                if ($statusCode -eq 429) {
                    # Rate limited - respect Retry-After header
                    $retryAfter = $_.Exception.Response.Headers["Retry-After"]
                    $waitSeconds = if ($retryAfter) { [int]$retryAfter } else { 30 }
                    Write-Warning "Rate limited. Waiting $waitSeconds seconds..."
                    Start-Sleep -Seconds $waitSeconds
                }
                elseif ($statusCode -eq 400) {
                    # Bad request - not transient, skip immediately
                    throw
                }
                elseif ($statusCode -eq 401 -or $statusCode -eq 403) {
                    Write-Warning "Access denied ($statusCode). Skipping."
                    throw
                }
                elseif ($retry -eq ($maxRetries - 1)) {
                    Write-Warning "API call failed after $maxRetries retries: $_"
                    throw
                }
                else {
                    $waitSeconds = [math]::Pow(2, $retry + 1)
                    Write-Warning "API call failed (attempt $($retry + 1)/$maxRetries). Retrying in $waitSeconds seconds..."
                    Start-Sleep -Seconds $waitSeconds
                }
            }
        }

        if ($null -eq $response) { break }

        if ($Paginate) {
            # Admin API returns items under "workspaces", standard API uses "value"
            $pageItems = $null
            if ($response.value) {
                $pageItems = $response.value
            } elseif ($response.workspaces) {
                $pageItems = $response.workspaces
            }

            if ($pageItems) {
                $allItems += $pageItems
                $continuationUrl = $response.continuationUri
                if (-not $continuationUrl -and $response.continuationToken) {
                    $separator = if ($Url -match '\?') { '&' } else { '?' }
                    $continuationUrl = "$Url${separator}continuationToken=$($response.continuationToken)"
                }
            }
            else {
                return $response
            }
        }
        else {
            return $response
        }
    } while ($continuationUrl)

    return $allItems
}
#endregion

#region Data Collection
function Get-Workspaces {
    param([string]$Token, [bool]$Admin)

    if ($Admin) {
        Write-Host "Retrieving workspaces via Admin API..." -ForegroundColor Cyan
        $url = "$script:FabricBaseUrl/admin/workspaces"
    }
    else {
        Write-Host "Retrieving workspaces for current user..." -ForegroundColor Cyan
        $url = "$script:FabricBaseUrl/workspaces"
    }

    $workspaces = Invoke-FabricApi -Url $url -Token $Token -Paginate

    # Normalize: Admin API returns 'name', standard API returns 'displayName'
    foreach ($ws in $workspaces) {
        if (-not $ws.displayName -and $ws.name) {
            $ws | Add-Member -NotePropertyName displayName -NotePropertyValue $ws.name -Force
        }
    }

    Write-Host "  Found $($workspaces.Count) workspaces" -ForegroundColor Green
    return $workspaces
}

function Get-WorkspaceItems {
    param([string]$Token, [string]$WorkspaceId, [string]$WorkspaceName)

    Write-Host "  Retrieving items for '$WorkspaceName'..." -ForegroundColor Gray
    try {
        $url = "$script:FabricBaseUrl/workspaces/$WorkspaceId/items"
        $items = Invoke-FabricApi -Url $url -Token $Token -Paginate
        Write-Host "    Found $(@($items).Count) items" -ForegroundColor Gray
        return $items
    }
    catch {
        Write-Warning "    Could not retrieve items for '$WorkspaceName': $_"
        return @()
    }
}

function Get-WorkspaceRoleAssignments {
    param([string]$Token, [string]$WorkspaceId, [string]$WorkspaceName)

    Write-Host "  Retrieving role assignments for '$WorkspaceName'..." -ForegroundColor Gray
    try {
        $url = "$script:FabricBaseUrl/workspaces/$WorkspaceId/roleAssignments"
        $roles = Invoke-FabricApi -Url $url -Token $Token -Paginate
        Write-Host "    Found $(@($roles).Count) role assignments" -ForegroundColor Gray
        return $roles
    }
    catch {
        Write-Warning "    Could not retrieve role assignments for '$WorkspaceName': $_"
        return @()
    }
}

# Item types that support OneLake data access roles
$script:OneLakeItemTypes = @("Lakehouse", "Warehouse", "MirroredDatabase", "MirroredWarehouse", "KQLDatabase")

function Get-SemanticModelPermissions {
    param([string]$PBIToken, [string]$WorkspaceId, [string]$ItemId, [string]$ItemName, [string]$ItemType)

    if ($ItemType -ne "SemanticModel") { return $null }

    try {
        $url = "https://api.powerbi.com/v1.0/myorg/groups/$WorkspaceId/datasets/$ItemId/users"
        $response = Invoke-FabricApi -Url $url -Token $PBIToken
        $users = if ($response.value) { $response.value } else { @($response) }
        if ($users.Count -gt 0) {
            Write-Host "      Semantic model permissions for '$ItemName': $($users.Count)" -ForegroundColor DarkCyan
        }
        return $users
    }
    catch {
        Write-Warning "      Could not retrieve semantic model permissions for '$ItemName': $_"
        return $null
    }
}

function Get-OneLakeDataAccessRoles {
    param([string]$Token, [string]$WorkspaceId, [string]$ItemId, [string]$ItemName, [string]$ItemType)

    if ($ItemType -notin $script:OneLakeItemTypes) { return $null }

    try {
        $url = "$script:FabricBaseUrl/workspaces/$WorkspaceId/items/$ItemId/dataAccessRoles"
        $response = Invoke-FabricApi -Url $url -Token $Token
        $roles = if ($response.value) { $response.value } else { @($response) }
        if ($roles.Count -gt 0) {
            Write-Host "      OneLake roles for '$ItemName': $($roles.Count)" -ForegroundColor DarkCyan
        }
        return $roles
    }
    catch {
        Write-Warning "      Could not retrieve OneLake data access roles for '$ItemName': $_"
        return $null
    }
}
#endregion

#region Main
Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host " Fabric Inventory Discovery Tool" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# Authenticate
$token = Get-FabricAccessToken -TenantId $TenantId
if (-not $token) {
    Write-Error "Could not obtain access token. Exiting."
    exit 1
}

Write-Host "Acquiring Power BI API token..." -ForegroundColor Cyan
$pbiToken = Get-PowerBIAccessToken
if (-not $pbiToken) {
    Write-Warning "Could not obtain Power BI token. Semantic model permissions will be skipped."
}

# Get workspaces
$workspaces = Get-Workspaces -Token $token -Admin $UseAdminApi.IsPresent

if (-not $workspaces -or $workspaces.Count -eq 0) {
    Write-Warning "No workspaces found. Check your permissions."
    exit 0
}

# Build inventory
$inventory = [ordered]@{
    scanDate    = (Get-Date -Format "o")
    collectedBy = (Get-AzContext).Account.Id
    tenantId    = (Get-AzContext).Tenant.Id
    useAdminApi = $UseAdminApi.IsPresent
    summary     = [ordered]@{
        totalWorkspaces          = 0
        totalItems               = 0
        totalRoleAssignments     = 0
        totalOneLakeAccessRoles      = 0
        totalSemanticModelPermissions = 0
        itemTypeCounts                = @{}
    }
    workspaces  = @()
}

$totalItems = 0
$totalRoles = 0
$totalOneLakeRoles = 0
$totalSemanticModelPerms = 0
$itemTypeCounts = @{}

$workspaceList = @($workspaces)
$wsCount = $workspaceList.Count

for ($i = 0; $i -lt $wsCount; $i++) {
    $ws = $workspaceList[$i]
    $pctComplete = [math]::Round(($i / $wsCount) * 100)
    $wsName = if ($ws.displayName) { $ws.displayName } else { $ws.id }
    Write-Progress -Activity "Scanning workspaces" -Status "$wsName ($($i+1)/$wsCount)" -PercentComplete $pctComplete

    # Skip workspace types that don't support the items/roleAssignments API
    if ($ws.type -eq "Personal" -or $ws.type -eq "AdminWorkspace") {
        Write-Host "  Skipping '$wsName' (type: $($ws.type))" -ForegroundColor DarkGray
        $inventory.workspaces += [ordered]@{
            id              = $ws.id
            displayName     = $wsName
            description     = $ws.description
            type            = $ws.type
            state           = $ws.state
            capacityId      = $ws.capacityId
            items           = @()
            roleAssignments = @()
        }
        continue
    }

    # Get items
    $items = @(Get-WorkspaceItems -Token $token -WorkspaceId $ws.id -WorkspaceName $wsName)

    # Get role assignments
    $roleAssignments = @(Get-WorkspaceRoleAssignments -Token $token -WorkspaceId $ws.id -WorkspaceName $wsName)

    # Count item types
    foreach ($item in $items) {
        $typeName = if ($item.type) { $item.type } else { "Unknown" }
        if ($itemTypeCounts.ContainsKey($typeName)) {
            $itemTypeCounts[$typeName]++
        }
        else {
            $itemTypeCounts[$typeName] = 1
        }
    }

    # Get OneLake data access roles for applicable items
    Write-Host "  Checking OneLake data access roles..." -ForegroundColor Gray
    $itemsWithRoles = @($items | ForEach-Object {
        $oneLakeRoles = Get-OneLakeDataAccessRoles -Token $token -WorkspaceId $ws.id `
            -ItemId $_.id -ItemName $_.displayName -ItemType $_.type

        $oneLakeAccessRoles = $null
        if ($null -ne $oneLakeRoles -and @($oneLakeRoles).Count -gt 0) {
            $totalOneLakeRoles += @($oneLakeRoles).Count
            $oneLakeAccessRoles = @($oneLakeRoles | ForEach-Object {
                [ordered]@{
                    name          = $_.name
                    id            = $_.id
                    decisionRules = @($_.decisionRules | ForEach-Object {
                        [ordered]@{
                            effect    = $_.effect
                            permission = $_.permission
                        }
                    })
                    members       = @($_.members | ForEach-Object {
                        [ordered]@{
                            fabricItemMember = $_.fabricItemMember
                        }
                    })
                }
            })
        }

        # Semantic model permissions
        $semanticModelPerms = $null
        if ($pbiToken -and $_.type -eq "SemanticModel") {
            $smUsers = Get-SemanticModelPermissions -PBIToken $pbiToken -WorkspaceId $ws.id `
                -ItemId $_.id -ItemName $_.displayName -ItemType $_.type
            if ($null -ne $smUsers -and @($smUsers).Count -gt 0) {
                $totalSemanticModelPerms += @($smUsers).Count
                $semanticModelPerms = @($smUsers | ForEach-Object {
                    [ordered]@{
                        displayName            = $_.displayName
                        emailAddress           = $_.emailAddress
                        identifier             = $_.identifier
                        principalType          = $_.principalType
                        datasetUserAccessRight = $_.datasetUserAccessRight
                    }
                })
            }
        }

        [ordered]@{
            id                      = $_.id
            displayName             = $_.displayName
            description             = $_.description
            type                    = $_.type
            oneLakeDataAccessRoles  = $oneLakeAccessRoles
            semanticModelPermissions = $semanticModelPerms
        }
    })

    $totalItems += $items.Count
    $totalRoles += $roleAssignments.Count

    # Build workspace entry
    $wsEntry = [ordered]@{
        id              = $ws.id
        displayName     = $wsName
        description     = $ws.description
        type            = $ws.type
        state           = $ws.state
        capacityId      = $ws.capacityId
        capacityAssignmentProgress = $ws.capacityAssignmentProgress
        items           = $itemsWithRoles
        roleAssignments = @($roleAssignments | ForEach-Object {
            [ordered]@{
                id        = $_.id
                principal = [ordered]@{
                    id          = $_.principal.id
                    displayName = $_.principal.displayName
                    type        = $_.principal.type
                    # userDetails may include servicePrincipalDetails, groupDetails, etc.
                }
                role      = $_.role
            }
        })
    }

    $inventory.workspaces += $wsEntry

    # Small delay to avoid throttling
    Start-Sleep -Milliseconds 200
}

Write-Progress -Activity "Scanning workspaces" -Completed

# Update summary
$inventory.summary.totalWorkspaces = $wsCount
$inventory.summary.totalItems = $totalItems
$inventory.summary.totalRoleAssignments = $totalRoles
$inventory.summary.totalOneLakeAccessRoles = $totalOneLakeRoles
$inventory.summary.totalSemanticModelPermissions = $totalSemanticModelPerms
$inventory.summary.itemTypeCounts = $itemTypeCounts

# Export to JSON
$inventory | ConvertTo-Json -Depth 20 | Out-File -FilePath $OutputPath -Encoding UTF8

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host " Inventory Complete" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host "  Workspaces:          $wsCount" -ForegroundColor White
Write-Host "  Total Items:         $totalItems" -ForegroundColor White
Write-Host "  Role Assignments:    $totalRoles" -ForegroundColor White
Write-Host "  OneLake Access Roles:  $totalOneLakeRoles" -ForegroundColor White
Write-Host "  Semantic Model Perms: $totalSemanticModelPerms" -ForegroundColor White
Write-Host "  Output:               $OutputPath" -ForegroundColor White
Write-Host ""
Write-Host "Run .\Generate-FabricReport.ps1 to create the HTML report." -ForegroundColor Yellow
#endregion
