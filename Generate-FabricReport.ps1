<#
.SYNOPSIS
    Generates an interactive HTML architecture report from Fabric inventory data.

.DESCRIPTION
    Reads the JSON file produced by Get-FabricInventory.ps1 and generates a
    self-contained HTML page with:
    - Summary dashboard with key metrics
    - Interactive workspace cards showing items grouped by type
    - Permission/role assignment tables per workspace
    - Search and filter capabilities
    - Collapsible sections for easy navigation
    - Visual item-type icons and color coding

.PARAMETER InputPath
    Path to the FabricInventory.json file. Defaults to .\FabricInventory.json

.PARAMETER OutputPath
    Path for the output HTML file. Defaults to .\FabricArchitectureReport.html

.PARAMETER Title
    Title for the report. Defaults to "Fabric Architecture & Permissions Report"

.EXAMPLE
    .\Generate-FabricReport.ps1
    .\Generate-FabricReport.ps1 -InputPath ".\FabricInventory.json" -OutputPath ".\Report.html"
#>

[CmdletBinding()]
param(
    [string]$InputPath = ".\FabricInventory.json",
    [string]$OutputPath = ".\FabricArchitectureReport.html",
    [string]$Title = "Fabric Architecture &amp; Permissions Report"
)

$ErrorActionPreference = "Stop"

# Validate input
if (-not (Test-Path $InputPath)) {
    Write-Error "Input file not found: $InputPath. Run Get-FabricInventory.ps1 first."
    exit 1
}

Write-Host "Reading inventory data from $InputPath..." -ForegroundColor Cyan
$inventory = Get-Content -Path $InputPath -Raw | ConvertFrom-Json

# Build item type icon mapping (SVG-based)
$itemTypeConfig = @{
    "Lakehouse"       = @{ icon = "&#x1F3E0;"; color = "#0078D4"; label = "Lakehouse" }
    "Warehouse"       = @{ icon = "&#x1F3ED;"; color = "#6B2FA0"; label = "Warehouse" }
    "SemanticModel"   = @{ icon = "&#x1F4CA;"; color = "#E8590C"; label = "Semantic Model" }
    "Report"          = @{ icon = "&#x1F4C4;"; color = "#2E7D32"; label = "Report" }
    "Dashboard"       = @{ icon = "&#x1F4CB;"; color = "#00897B"; label = "Dashboard" }
    "Notebook"        = @{ icon = "&#x1F4D3;"; color = "#F57C00"; label = "Notebook" }
    "DataPipeline"    = @{ icon = "&#x1F504;"; color = "#5C4EE5"; label = "Data Pipeline" }
    "Dataflow"        = @{ icon = "&#x1F300;"; color = "#0097A7"; label = "Dataflow" }
    "DataflowGen2"    = @{ icon = "&#x1F300;"; color = "#0097A7"; label = "Dataflow Gen2" }
    "Eventstream"     = @{ icon = "&#x26A1;"; color = "#D32F2F"; label = "Eventstream" }
    "KQLDatabase"     = @{ icon = "&#x1F5C4;"; color = "#37474F"; label = "KQL Database" }
    "KQLQueryset"     = @{ icon = "&#x1F50D;"; color = "#546E7A"; label = "KQL Queryset" }
    "MLModel"         = @{ icon = "&#x1F916;"; color = "#7B1FA2"; label = "ML Model" }
    "MLExperiment"    = @{ icon = "&#x1F9EA;"; color = "#8E24AA"; label = "ML Experiment" }
    "SparkJobDefinition" = @{ icon = "&#x2728;"; color = "#FF6F00"; label = "Spark Job" }
    "SQLEndpoint"     = @{ icon = "&#x1F4BE;"; color = "#1565C0"; label = "SQL Endpoint" }
    "Eventhouse"      = @{ icon = "&#x1F3E2;"; color = "#AD1457"; label = "Eventhouse" }
    "MirroredDatabase" = @{ icon = "&#x1F503;"; color = "#00695C"; label = "Mirrored Database" }
    "MirroredWarehouse" = @{ icon = "&#x1F503;"; color = "#4527A0"; label = "Mirrored Warehouse" }
    "GraphQLApi"      = @{ icon = "&#x1F310;"; color = "#E91E63"; label = "GraphQL API" }
    "Reflex"          = @{ icon = "&#x1F514;"; color = "#C62828"; label = "Reflex" }
    "Environment"     = @{ icon = "&#x2699;"; color = "#455A64"; label = "Environment" }
}
$defaultItemConfig = @{ icon = "&#x1F4E6;"; color = "#607D8B"; label = "" }

# Role color mapping
$roleColors = @{
    "Admin"       = "#D32F2F"
    "Member"      = "#E8590C"
    "Contributor" = "#0078D4"
    "Viewer"      = "#2E7D32"
}

#region Build HTML Sections

# Build summary cards
$itemTypeCount = @($inventory.summary.itemTypeCounts.PSObject.Properties).Count
$summaryHtml = @"
<div class="summary-grid">
    <div class="summary-card">
        <div class="summary-number">$($inventory.summary.totalWorkspaces)</div>
        <div class="summary-label">Workspaces</div>
    </div>
    <div class="summary-card">
        <div class="summary-number">$($inventory.summary.totalItems)</div>
        <div class="summary-label">Total Items</div>
    </div>
    <div class="summary-card">
        <div class="summary-number">$($inventory.summary.totalRoleAssignments)</div>
        <div class="summary-label">Role Assignments</div>
    </div>
    <div class="summary-card">
        <div class="summary-number">$($inventory.summary.totalOneLakeAccessRoles)</div>
        <div class="summary-label">OneLake Access Roles</div>
    </div>
    <div class="summary-card">
        <div class="summary-number">$($inventory.summary.totalSemanticModelPermissions)</div>
        <div class="summary-label">Semantic Model Permissions</div>
    </div>
    <div class="summary-card">
        <div class="summary-number">$itemTypeCount</div>
        <div class="summary-label">Item Types</div>
    </div>
</div>
"@

# Build item type breakdown
$typeBreakdownHtml = ""
if ($itemTypeCount -gt 0) {
    $typeBreakdownHtml = '<div class="type-breakdown"><h3>Item Type Distribution</h3><div class="type-chips">'
    foreach ($prop in ($inventory.summary.itemTypeCounts.PSObject.Properties | Sort-Object Value -Descending)) {
        $cfg = if ($itemTypeConfig.ContainsKey($prop.Name)) { $itemTypeConfig[$prop.Name] } else { $defaultItemConfig }
        $label = if ($cfg.label) { $cfg.label } else { $prop.Name }
        $typeBreakdownHtml += "<span class='type-chip' style='border-left: 4px solid $($cfg.color)'>$($cfg.icon) $label <strong>$($prop.Value)</strong></span>"
    }
    $typeBreakdownHtml += '</div></div>'
}

# Build workspace sections
$workspacesHtml = ""
$wsIndex = 0
foreach ($ws in ($inventory.workspaces | Sort-Object { if ($_.state -eq "Active") { 0 } else { 1 } }, { $_.displayName })) {
    $wsIndex++
    $wsState = $ws.state
    $stateClass = if ($wsState -eq "Active") { "state-active" } elseif ($wsState) { "state-other" } else { "" }

    # Items grouped by type
    $itemsByType = @{}
    foreach ($item in $ws.items) {
        $t = if ($item.type) { $item.type } else { "Unknown" }
        if (-not $itemsByType.ContainsKey($t)) { $itemsByType[$t] = @() }
        $itemsByType[$t] += $item
    }

    $itemsHtml = ""
    if ($ws.items.Count -eq 0) {
        $itemsHtml = '<div class="empty-state">No items in this workspace</div>'
    }
    else {
        foreach ($typeName in ($itemsByType.Keys | Sort-Object)) {
            $cfg = if ($itemTypeConfig.ContainsKey($typeName)) { $itemTypeConfig[$typeName] } else { $defaultItemConfig }
            $label = if ($cfg.label) { $cfg.label } else { $typeName }
            $typeItems = $itemsByType[$typeName]

            $itemsHtml += @"
<div class="item-type-group">
    <div class="item-type-header" style="border-left: 4px solid $($cfg.color)">
        <span class="item-type-icon">$($cfg.icon)</span>
        <span class="item-type-name">$([System.Web.HttpUtility]::HtmlEncode($label))</span>
        <span class="item-count">$($typeItems.Count)</span>
    </div>
    <div class="item-list">
"@
            foreach ($item in ($typeItems | Sort-Object { $_.displayName })) {
                $encodedName = [System.Web.HttpUtility]::HtmlEncode($item.displayName)
                $encodedDesc = if ($item.description) { [System.Web.HttpUtility]::HtmlEncode($item.description) } else { "" }
                $descHtml = if ($encodedDesc) { "<span class='item-desc'>$encodedDesc</span>" } else { "" }

                # OneLake data access roles badge
                $oneLakeHtml = ""
                if ($item.oneLakeDataAccessRoles -and @($item.oneLakeDataAccessRoles).Count -gt 0) {
                    $roleCount = @($item.oneLakeDataAccessRoles).Count
                    $oneLakeHtml = "<span class='onelake-badge' title='$roleCount OneLake data access role(s)'>&#x1F512; $roleCount</span>"
                }

                # Semantic model permissions badge
                $smBadgeHtml = ""
                if ($item.semanticModelPermissions -and @($item.semanticModelPermissions).Count -gt 0) {
                    $smCount = @($item.semanticModelPermissions).Count
                    $smBadgeHtml = "<span class='sm-badge' title='$smCount semantic model permission(s)'>&#x1F4CA; $smCount</span>"
                }

                $itemsHtml += "        <div class='item-entry' data-name='$encodedName'><span class='item-name'>$encodedName</span>$descHtml$oneLakeHtml$smBadgeHtml</div>`n"
            }
            $itemsHtml += "    </div></div>`n"
        }
    }

    # Role assignments table
    $rolesHtml = ""
    if ($ws.roleAssignments.Count -eq 0) {
        $rolesHtml = '<div class="empty-state">No role assignments found</div>'
    }
    else {
        $rolesHtml = @"
<table class="permissions-table">
    <thead>
        <tr>
            <th>Principal</th>
            <th>Type</th>
            <th>Role</th>
        </tr>
    </thead>
    <tbody>
"@
        foreach ($ra in ($ws.roleAssignments | Sort-Object { $_.role }, { $_.principal.displayName })) {
            $principalName = [System.Web.HttpUtility]::HtmlEncode($ra.principal.displayName)
            if (-not $principalName) { $principalName = $ra.principal.id }
            $principalType = if ($ra.principal.type) { $ra.principal.type } else { "Unknown" }
            $role = if ($ra.role) { $ra.role } else { "Unknown" }
            $roleColor = if ($role -and $roleColors.ContainsKey($role)) { $roleColors[$role] } else { "#607D8B" }

            $typeIcon = switch ($principalType) {
                "User"              { "&#x1F464;" }
                "Group"             { "&#x1F465;" }
                "ServicePrincipal"  { "&#x1F916;" }
                "ServicePrincipalProfile" { "&#x1F916;" }
                default             { "&#x2753;" }
            }

            $rolesHtml += @"
        <tr>
            <td>$principalName</td>
            <td><span class="principal-type">$typeIcon $([System.Web.HttpUtility]::HtmlEncode($principalType))</span></td>
            <td><span class="role-badge" style="background-color: $roleColor">$([System.Web.HttpUtility]::HtmlEncode($role))</span></td>
        </tr>
"@
        }
        $rolesHtml += "    </tbody></table>"
    }

    # OneLake data access roles section
    $oneLakeTotalCount = 0
    $oneLakeSectionHtml = ""
    $itemsWithOneLake = @($ws.items | Where-Object { $_.oneLakeDataAccessRoles -and @($_.oneLakeDataAccessRoles).Count -gt 0 })

    if ($itemsWithOneLake.Count -eq 0) {
        $oneLakeSectionHtml = '<div class="empty-state">No OneLake data access roles configured</div>'
    }
    else {
        foreach ($olItem in ($itemsWithOneLake | Sort-Object { $_.displayName })) {
            $olItemName = [System.Web.HttpUtility]::HtmlEncode($olItem.displayName)
            $olItemType = if ($olItem.type) { $olItem.type } else { "Unknown" }
            $olCfg = if ($itemTypeConfig.ContainsKey($olItemType)) { $itemTypeConfig[$olItemType] } else { $defaultItemConfig }
            $olLabel = if ($olCfg.label) { $olCfg.label } else { $olItemType }
            $rolesList = @($olItem.oneLakeDataAccessRoles)
            $oneLakeTotalCount += $rolesList.Count

            $oneLakeSectionHtml += @"
<div class="onelake-item-group">
    <div class="onelake-item-header">
        <span>$($olCfg.icon) <strong>$olItemName</strong> <span class="text-muted">($([System.Web.HttpUtility]::HtmlEncode($olLabel)))</span></span>
        <span class="item-count">$($rolesList.Count) role(s)</span>
    </div>
    <table class="permissions-table">
        <thead><tr><th>Role Name</th><th>Permission</th><th>Members</th></tr></thead>
        <tbody>
"@
            foreach ($dar in $rolesList) {
                $darName = [System.Web.HttpUtility]::HtmlEncode($dar.name)
                $permissions = @($dar.decisionRules | ForEach-Object { "$($_.effect): $($_.permission)" }) -join ", "
                $membersList = @()
                foreach ($m in $dar.members) {
                    if ($m.fabricItemMember) {
                        $mSource = $m.fabricItemMember.sourcePath
                        $mItemAccess = $m.fabricItemMember.itemAccessType
                        if ($mSource) { $membersList += [System.Web.HttpUtility]::HtmlEncode($mSource) }
                        elseif ($mItemAccess) { $membersList += [System.Web.HttpUtility]::HtmlEncode("ItemAccess: $mItemAccess") }
                        else { $membersList += "Fabric item member" }
                    }
                }
                $membersDisplay = if ($membersList.Count -gt 0) { $membersList -join "<br>" } else { "<span class='text-muted'>No members</span>" }

                $oneLakeSectionHtml += @"
        <tr>
            <td><span class="role-badge" style="background-color: #37474F">$darName</span></td>
            <td>$([System.Web.HttpUtility]::HtmlEncode($permissions))</td>
            <td>$membersDisplay</td>
        </tr>
"@
            }
            $oneLakeSectionHtml += "    </tbody></table></div>`n"
        }
    }

    # Semantic model permissions section
    $smTotalCount = 0
    $smSectionHtml = ""
    $itemsWithSM = @($ws.items | Where-Object { $_.semanticModelPermissions -and @($_.semanticModelPermissions).Count -gt 0 })

    if ($itemsWithSM.Count -eq 0) {
        $smSectionHtml = '<div class="empty-state">No item-level semantic model permissions found</div>'
    }
    else {
        foreach ($smItem in ($itemsWithSM | Sort-Object { $_.displayName })) {
            $smItemName = [System.Web.HttpUtility]::HtmlEncode($smItem.displayName)
            $permsList = @($smItem.semanticModelPermissions)
            $smTotalCount += $permsList.Count

            $smSectionHtml += @"
<div class="onelake-item-group">
    <div class="onelake-item-header">
        <span>&#x1F4CA; <strong>$smItemName</strong> <span class="text-muted">(Semantic Model)</span></span>
        <span class="item-count">$($permsList.Count) permission(s)</span>
    </div>
    <table class="permissions-table">
        <thead><tr><th>Principal</th><th>Type</th><th>Access Right</th></tr></thead>
        <tbody>
"@
            foreach ($perm in ($permsList | Sort-Object { $_.datasetUserAccessRight }, { $_.displayName })) {
                $permName = [System.Web.HttpUtility]::HtmlEncode($perm.displayName)
                if (-not $permName) { $permName = [System.Web.HttpUtility]::HtmlEncode($perm.emailAddress) }
                if (-not $permName) { $permName = $perm.identifier }
                $permType = if ($perm.principalType) { $perm.principalType } else { "Unknown" }
                $accessRight = if ($perm.datasetUserAccessRight) { $perm.datasetUserAccessRight } else { "Unknown" }

                $smRoleColor = switch -Wildcard ($accessRight) {
                    "*Write*"   { "#D32F2F" }
                    "*ReadAll*" { "#E8590C" }
                    "*Build*"   { "#0078D4" }
                    "*Read*"    { "#2E7D32" }
                    default     { "#607D8B" }
                }

                $typeIcon = switch ($permType) {
                    "User"  { "&#x1F464;" }
                    "Group" { "&#x1F465;" }
                    "App"   { "&#x1F916;" }
                    default { "&#x2753;" }
                }

                $smSectionHtml += @"
        <tr>
            <td>$permName</td>
            <td><span class="principal-type">$typeIcon $([System.Web.HttpUtility]::HtmlEncode($permType))</span></td>
            <td><span class="role-badge" style="background-color: $smRoleColor">$([System.Web.HttpUtility]::HtmlEncode($accessRight))</span></td>
        </tr>
"@
            }
            $smSectionHtml += "    </tbody></table></div>`n"
        }
    }

    $encodedWsName = [System.Web.HttpUtility]::HtmlEncode($ws.displayName)
    $encodedWsDesc = if ($ws.description) { [System.Web.HttpUtility]::HtmlEncode($ws.description) } else { "" }
    $descLine = if ($encodedWsDesc) { "<p class='ws-description'>$encodedWsDesc</p>" } else { "" }

    $workspacesHtml += @"
<div class="workspace-card" data-workspace="$encodedWsName">
    <div class="workspace-header" onclick="toggleWorkspace(this)">
        <div class="ws-header-left">
            <span class="collapse-icon">&#x25B6;</span>
            <h2 class="ws-title">$encodedWsName</h2>
            $(if ($wsState) { "<span class='ws-state $stateClass'>$([System.Web.HttpUtility]::HtmlEncode($wsState))</span>" })
        </div>
        <div class="ws-header-right">
            <span class="ws-stat">&#x1F4E6; $($ws.items.Count) items</span>
            <span class="ws-stat">&#x1F464; $($ws.roleAssignments.Count) assignments</span>
        </div>
    </div>
    <div class="workspace-body" style="display:none;">
        $descLine
        <div class="ws-section">
            <h3 class="section-title" onclick="toggleSection(this)"><span class="section-icon">&#x25B6;</span> Items ($($ws.items.Count))</h3>
            <div class="section-content">$itemsHtml</div>
        </div>
        <div class="ws-section">
            <h3 class="section-title" onclick="toggleSection(this)"><span class="section-icon">&#x25B6;</span> Permissions ($($ws.roleAssignments.Count))</h3>
            <div class="section-content">$rolesHtml</div>
        </div>
        <div class="ws-section">
            <h3 class="section-title" onclick="toggleSection(this)"><span class="section-icon">&#x25B6;</span> &#x1F512; OneLake Security ($oneLakeTotalCount)</h3>
            <div class="section-content">$oneLakeSectionHtml</div>
        </div>
        <div class="ws-section">
            <h3 class="section-title" onclick="toggleSection(this)"><span class="section-icon">&#x25B6;</span> &#x1F4CA; Semantic Model Permissions ($smTotalCount)</h3>
            <div class="section-content">$smSectionHtml</div>
        </div>
    </div>
</div>
"@
}
#endregion

#region Assemble Full HTML
$html = @"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>$Title</title>
    <style>
        :root {
            --bg-primary: #f5f5f5;
            --bg-card: #ffffff;
            --text-primary: #1a1a1a;
            --text-secondary: #555;
            --text-muted: #888;
            --border: #e0e0e0;
            --accent: #0078D4;
            --shadow: 0 2px 8px rgba(0,0,0,0.08);
        }

        * { margin: 0; padding: 0; box-sizing: border-box; }

        body {
            font-family: 'Segoe UI', -apple-system, BlinkMacSystemFont, sans-serif;
            background: var(--bg-primary);
            color: var(--text-primary);
            line-height: 1.5;
        }

        .container {
            max-width: 1400px;
            margin: 0 auto;
            padding: 24px;
        }

        /* Header */
        .report-header {
            background: linear-gradient(135deg, #0078D4 0%, #106EBE 50%, #5C4EE5 100%);
            color: white;
            padding: 32px 40px;
            border-radius: 12px;
            margin-bottom: 24px;
            box-shadow: 0 4px 16px rgba(0,120,212,0.3);
        }
        .report-header h1 { font-size: 28px; font-weight: 600; margin-bottom: 8px; }
        .report-header .meta {
            font-size: 13px;
            opacity: 0.85;
            display: flex;
            gap: 24px;
            flex-wrap: wrap;
        }

        /* Summary */
        .summary-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
            gap: 16px;
            margin-bottom: 24px;
        }
        .summary-card {
            background: var(--bg-card);
            border-radius: 10px;
            padding: 24px;
            text-align: center;
            box-shadow: var(--shadow);
            border-top: 4px solid var(--accent);
        }
        .summary-number {
            font-size: 36px;
            font-weight: 700;
            color: var(--accent);
        }
        .summary-label {
            font-size: 14px;
            color: var(--text-secondary);
            margin-top: 4px;
        }

        /* Type breakdown */
        .type-breakdown {
            background: var(--bg-card);
            border-radius: 10px;
            padding: 20px 24px;
            margin-bottom: 24px;
            box-shadow: var(--shadow);
        }
        .type-breakdown h3 { margin-bottom: 12px; font-size: 16px; }
        .type-chips { display: flex; flex-wrap: wrap; gap: 10px; }
        .type-chip {
            background: #f8f9fa;
            padding: 8px 14px;
            border-radius: 6px;
            font-size: 13px;
            display: flex;
            align-items: center;
            gap: 6px;
        }

        /* Search & Filter */
        .toolbar {
            display: flex;
            gap: 12px;
            margin-bottom: 20px;
            flex-wrap: wrap;
            align-items: center;
        }
        .search-input {
            flex: 1;
            min-width: 250px;
            padding: 10px 16px;
            border: 2px solid var(--border);
            border-radius: 8px;
            font-size: 14px;
            transition: border-color 0.2s;
        }
        .search-input:focus {
            outline: none;
            border-color: var(--accent);
        }
        .btn {
            padding: 10px 20px;
            border: none;
            border-radius: 8px;
            font-size: 14px;
            cursor: pointer;
            font-weight: 500;
            transition: background 0.2s;
        }
        .btn-primary { background: var(--accent); color: white; }
        .btn-primary:hover { background: #106EBE; }
        .btn-secondary { background: #e8e8e8; color: var(--text-primary); }
        .btn-secondary:hover { background: #d0d0d0; }

        /* Workspace Cards */
        .workspace-card {
            background: var(--bg-card);
            border-radius: 10px;
            margin-bottom: 12px;
            box-shadow: var(--shadow);
            overflow: hidden;
            border-left: 4px solid var(--accent);
        }
        .workspace-header {
            padding: 16px 20px;
            cursor: pointer;
            display: flex;
            justify-content: space-between;
            align-items: center;
            user-select: none;
            transition: background 0.15s;
        }
        .workspace-header:hover { background: #f8f9ff; }
        .ws-header-left { display: flex; align-items: center; gap: 12px; }
        .ws-header-right { display: flex; gap: 16px; }
        .collapse-icon {
            font-size: 12px;
            transition: transform 0.2s;
            color: var(--text-muted);
        }
        .collapse-icon.expanded { transform: rotate(90deg); }
        .ws-title { font-size: 18px; font-weight: 600; }
        .ws-state {
            font-size: 11px;
            padding: 2px 10px;
            border-radius: 12px;
            font-weight: 500;
        }
        .state-active { background: #E8F5E9; color: #2E7D32; }
        .state-other { background: #FFF3E0; color: #E65100; }
        .ws-stat { font-size: 13px; color: var(--text-secondary); }
        .ws-description {
            font-size: 14px;
            color: var(--text-secondary);
            padding: 0 20px 12px;
            font-style: italic;
        }

        .workspace-body { padding: 0 20px 20px; }

        /* Sections */
        .ws-section { margin-top: 16px; }
        .section-title {
            font-size: 15px;
            font-weight: 600;
            color: var(--text-secondary);
            cursor: pointer;
            padding: 8px 0;
            user-select: none;
            display: flex;
            align-items: center;
            gap: 8px;
        }
        .section-title:hover { color: var(--accent); }
        .section-icon {
            font-size: 10px;
            transition: transform 0.2s;
        }
        .section-icon.expanded { transform: rotate(90deg); }
        .section-content { margin-top: 8px; }

        /* Items */
        .item-type-group { margin-bottom: 12px; }
        .item-type-header {
            display: flex;
            align-items: center;
            gap: 8px;
            padding: 8px 12px;
            background: #f8f9fa;
            border-radius: 6px;
            margin-bottom: 4px;
        }
        .item-type-icon { font-size: 16px; }
        .item-type-name { font-weight: 600; font-size: 14px; }
        .item-count {
            background: #e0e0e0;
            color: var(--text-secondary);
            padding: 1px 8px;
            border-radius: 10px;
            font-size: 12px;
            font-weight: 600;
        }
        .item-list { padding-left: 20px; }
        .item-entry {
            padding: 4px 8px;
            font-size: 13px;
            border-bottom: 1px solid #f0f0f0;
            display: flex;
            align-items: baseline;
            gap: 12px;
        }
        .item-entry:last-child { border-bottom: none; }
        .item-name { font-weight: 500; }
        .item-desc { color: var(--text-muted); font-size: 12px; }

        /* Permissions table */
        .permissions-table {
            width: 100%;
            border-collapse: collapse;
            font-size: 13px;
        }
        .permissions-table th {
            background: #f8f9fa;
            padding: 10px 14px;
            text-align: left;
            font-weight: 600;
            border-bottom: 2px solid var(--border);
        }
        .permissions-table td {
            padding: 8px 14px;
            border-bottom: 1px solid #f0f0f0;
        }
        .permissions-table tr:hover td { background: #f8f9ff; }
        .role-badge {
            display: inline-block;
            padding: 2px 10px;
            border-radius: 12px;
            color: white;
            font-size: 12px;
            font-weight: 500;
        }
        .principal-type {
            font-size: 12px;
            color: var(--text-secondary);
        }

        .empty-state {
            padding: 20px;
            text-align: center;
            color: var(--text-muted);
            font-style: italic;
        }

        /* OneLake Security */
        .onelake-badge {
            background: #37474F;
            color: white;
            padding: 1px 8px;
            border-radius: 10px;
            font-size: 11px;
            font-weight: 500;
            margin-left: 8px;
            white-space: nowrap;
        }
        .onelake-item-group {
            margin-bottom: 16px;
            border: 1px solid #e0e0e0;
            border-radius: 8px;
            overflow: hidden;
        }
        .onelake-item-header {
            display: flex;
            justify-content: space-between;
            align-items: center;
            padding: 10px 14px;
            background: #f8f9fa;
            font-size: 14px;
        }
        .text-muted { color: var(--text-muted); }
        .sm-badge {
            background: #E8590C;
            color: white;
            padding: 1px 8px;
            border-radius: 10px;
            font-size: 11px;
            font-weight: 500;
            margin-left: 8px;
            white-space: nowrap;
        }

        /* Print */
        @media print {
            body { background: white; }
            .toolbar { display: none; }
            .workspace-body { display: block !important; }
            .section-content { display: block !important; }
            .workspace-card { break-inside: avoid; }
        }

        /* Responsive */
        @media (max-width: 768px) {
            .container { padding: 12px; }
            .report-header { padding: 20px; }
            .report-header h1 { font-size: 22px; }
            .workspace-header { flex-direction: column; align-items: flex-start; gap: 8px; }
            .ws-header-right { margin-left: 24px; }
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="report-header">
            <h1>&#x1F3D7;&#xFE0F; $Title</h1>
            <div class="meta">
                <span>&#x1F4C5; Scanned: $($inventory.scanDate)</span>
                <span>&#x1F464; Collected by: $([System.Web.HttpUtility]::HtmlEncode($inventory.collectedBy))</span>
                <span>&#x1F3E2; Tenant: $([System.Web.HttpUtility]::HtmlEncode($inventory.tenantId))</span>
            </div>
        </div>

        $summaryHtml

        $typeBreakdownHtml

        <div class="toolbar">
            <input type="text" class="search-input" id="searchInput" placeholder="&#x1F50D; Search workspaces, items, or principals..." oninput="filterWorkspaces()">
            <button class="btn btn-primary" onclick="expandAll()">Expand All</button>
            <button class="btn btn-secondary" onclick="collapseAll()">Collapse All</button>
            <button class="btn btn-secondary" onclick="window.print()">&#x1F5A8; Print</button>
        </div>

        <div id="workspaceContainer">
            $workspacesHtml
        </div>
    </div>

    <script>
        function toggleWorkspace(header) {
            const body = header.nextElementSibling;
            const icon = header.querySelector('.collapse-icon');
            if (body.style.display === 'none') {
                body.style.display = 'block';
                icon.classList.add('expanded');
            } else {
                body.style.display = 'none';
                icon.classList.remove('expanded');
            }
        }

        function toggleSection(title) {
            const content = title.nextElementSibling;
            const icon = title.querySelector('.section-icon');
            if (content.style.display === 'none') {
                content.style.display = 'block';
                icon.classList.add('expanded');
            } else {
                content.style.display = 'none';
                icon.classList.remove('expanded');
            }
        }

        function expandAll() {
            document.querySelectorAll('.workspace-body').forEach(el => el.style.display = 'block');
            document.querySelectorAll('.section-content').forEach(el => el.style.display = 'block');
            document.querySelectorAll('.collapse-icon, .section-icon').forEach(el => el.classList.add('expanded'));
        }

        function collapseAll() {
            document.querySelectorAll('.workspace-body').forEach(el => el.style.display = 'none');
            document.querySelectorAll('.collapse-icon, .section-icon').forEach(el => el.classList.remove('expanded'));
        }

        function filterWorkspaces() {
            const query = document.getElementById('searchInput').value.toLowerCase();
            document.querySelectorAll('.workspace-card').forEach(card => {
                const text = card.textContent.toLowerCase();
                card.style.display = text.includes(query) ? '' : 'none';
                if (query && text.includes(query)) {
                    card.querySelector('.workspace-body').style.display = 'block';
                    card.querySelector('.collapse-icon').classList.add('expanded');
                }
            });
        }
    </script>
</body>
</html>
"@
#endregion

# Write HTML file
$html | Out-File -FilePath $OutputPath -Encoding UTF8

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host " HTML Report Generated" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host "  Output: $OutputPath" -ForegroundColor White
Write-Host "  Workspaces: $($inventory.summary.totalWorkspaces)" -ForegroundColor White
Write-Host "  Items: $($inventory.summary.totalItems)" -ForegroundColor White
Write-Host ""
Write-Host "Open the HTML file in a browser to view the report." -ForegroundColor Yellow
