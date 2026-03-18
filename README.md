# Fabric Data Permissions Discovery

Inventory Microsoft Fabric workspaces, items, and permissions, then generate an interactive HTML architecture report.

## Prerequisites

1. **PowerShell 5.1+** (or PowerShell 7+)
2. **Az PowerShell module** — install if not already present:
   ```powershell
   Install-Module Az.Accounts -Scope CurrentUser
   ```
3. **Fabric permissions** — one of:
   - **Fabric Administrator** role (required for `-UseAdminApi` to scan all tenant workspaces)
   - **Workspace access** (without `-UseAdminApi`, only workspaces you have access to are returned)

## Quick Start

### Step 1: Collect Inventory

```powershell
# Scan all workspaces in the tenant (requires Fabric Admin role)
.\Get-FabricInventory.ps1 -UseAdminApi

# Or scan only workspaces you have access to
.\Get-FabricInventory.ps1
```

This authenticates via Azure AD, calls the Fabric REST APIs, and saves the results to `FabricInventory.json`.

### Step 2: Generate HTML Report

```powershell
.\Generate-FabricReport.ps1
```

This reads `FabricInventory.json` and produces `FabricArchitectureReport.html` — a self-contained HTML file you can open in any browser.

## Parameters

### Get-FabricInventory.ps1

| Parameter | Type | Default | Description |
|---|---|---|---|
| `-OutputPath` | string | `.\FabricInventory.json` | Output JSON file path |
| `-TenantId` | string | (current context) | Azure AD tenant ID |
| `-UseAdminApi` | switch | `$false` | Use Admin API to list all tenant workspaces |

### Generate-FabricReport.ps1

| Parameter | Type | Default | Description |
|---|---|---|---|
| `-InputPath` | string | `.\FabricInventory.json` | Input JSON file path |
| `-OutputPath` | string | `.\FabricArchitectureReport.html` | Output HTML file path |
| `-Title` | string | `Fabric Architecture & Permissions Report` | Report title |

## What Gets Collected

| Category | Details |
|---|---|
| **Workspaces** | ID, name, description, state, capacity ID |
| **Items** | All Fabric item types — Lakehouses, Warehouses, Semantic Models, Reports, Notebooks, Pipelines, Dataflows, Eventstreams, KQL Databases, ML Models, Environments, and more |
| **Workspace Permissions** | Role assignments — principal name, type (User / Group / Service Principal), and role (Admin / Member / Contributor / Viewer) |
| **OneLake Security** | Data access roles on Lakehouses, Warehouses, Mirrored Databases, and KQL Databases — role name, decision rules, and members |
| **Semantic Model Permissions** | Item-level permissions on Semantic Models — principal name, type, and access right (Read / ReadAll / Build / Write / Reshare) |

## HTML Report Features

- **Summary dashboard** with workspace, item, permission, OneLake, and semantic model counts
- **Item type distribution** chip view
- **Collapsible workspace cards** with items grouped by type
- **Workspace permissions tables** with color-coded role badges
- **OneLake security section** showing data access roles per item
- **Semantic model permissions section** with per-model user access rights
- **Search/filter** across all workspaces, items, and principals
- **Expand All / Collapse All** controls
- **Print-friendly** layout
- **Self-contained** single HTML file (no external dependencies)

## Data Flow

```
Azure AD Auth
     │
     ▼
Fabric REST APIs ──► FabricInventory.json ──► FabricArchitectureReport.html
  (Admin / User)          (raw data)              (visual report)
```

## Security Notes

- The access token is used only for the current session and is **not** persisted
- The JSON file may contain workspace names and user principal names — handle according to your organization's data classification policies
- No data is sent to external services — all processing is local
