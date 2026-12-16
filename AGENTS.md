# AGENTS.md

## Architecture overview

<!-- inferred: this repository is a collection of infrastructure assets and scripts, not one deployable application. -->
The repository contains independent Azure infrastructure definitions and operational tooling; no common runtime entry point or orchestrator was found.

```text
APIManagementServices/ACR-1956/
  PowerShell key-rotation utility ── Az.Accounts / Azure Resource Manager REST
  Pester tests                    ── mocked Azure calls

Azure/ARM Templates/              ── App Service and Application Insights templates
Terraform/load-balancer/          ── Azure Load Balancer resources
Build/                            ── legacy FAKE build launchers and PowerShell parser
```

<!-- inferred: the diagram groups assets by observed directory and implementation rather than a runtime dependency graph. -->
The PowerShell utility is dot-source safe and performs interactive APIM inventory and subscription-key rotation. The Terraform configuration describes a load balancer, while the ARM templates describe App Service plans, web apps (including staging-slot variants), and Application Insights. The build scripts are separate legacy tooling; no connection from them to the APIM utility or Terraform configuration was found.

## Solution / module map

| Module | Language | Framework | Role |
|---|---|---|---|
| `APIManagementServices/ACR-1956/` | PowerShell | PowerShell 7+; Pester 5+ test runner | APIM key-rotation utility, spec, and tests. The script documents Az.Accounts as its Azure dependency. |
| `Azure/ARM Templates/` | ARM JSON | Azure Resource Manager templates | App Service plans, web apps, staging slots, host-name bindings, and Application Insights resources. |
| `Terraform/load-balancer/` | Terraform HCL | AzureRM provider `~> 4.40.0`; Terraform `>= 0.14.9` | Azure Load Balancer, frontend/network, rules, probes, backend pool, and environment-specific variable/backend files. |
| `Build/` | Windows batch and PowerShell | FAKE launcher scripts; PowerShell parser | Legacy build-tool bootstrap scripts and a PowerShell syntax parser. |

<!-- inferred: the module roles are summarized from paths and resource/function definitions; the repository contains no solution/project manifest tying them together. -->

## Build & test commands

| Purpose | Command | Caveats |
|---|---|---|
| Run ACR-1956 Pester tests | `pwsh -NoProfile -File .\APIManagementServices\ACR-1956\tests\Invoke-Tests.ps1` | Requires PowerShell 7+ and Pester >= 5. The runner checks the installed Pester version. Tests provide Azure-command safety stubs/mocks; they are not a live Azure validation. |
| Check the test-runner prerequisite only | `pwsh -NoProfile -File .\APIManagementServices\ACR-1956\tests\Invoke-Tests.ps1 -CheckOnly` | Checks Pester >= 5 and exits without running the suite. |
| Legacy FAKE build | `Build\fake.cmd` or `Build\fake.5.cmd` | The scripts bootstrap .NET/FAKE packages and invoke `build.fsx`, but `build.fsx` is not present in the repository snapshot; therefore a complete build is not established. These scripts are Windows batch files. |

No repository-defined Terraform plan/apply or ARM deployment command was found. Do not infer deployment commands from the presence of templates/configuration.

## Project conventions

- The ACR-1956 script declares `#Requires -Version 7.0` and is designed to be dot-source safe (evidence: `APIManagementServices/ACR-1956/Invoke-ApimKeyRotation.ps1`).
- The ACR-1956 test runner requires Pester >= 5 and invokes the test suite through `Invoke-Pester` (evidence: `APIManagementServices/ACR-1956/tests/Invoke-Tests.ps1`).
- The APIM utility uses `SupportsShouldProcess`, explicit approval prompts, and safe report/result handling; tests are organized in `tests/*.Tests.ps1` (evidence: `APIManagementServices/ACR-1956/Invoke-ApimKeyRotation.ps1`, `APIManagementServices/ACR-1956/tests/`).
- Terraform input variables are declared in `variables.tf`; Azure subscription, tenant, service-principal app ID, and password are inputs without defaults. Supply sensitive values through an approved secret mechanism; do not commit them (evidence: `Terraform/load-balancer/variables.tf`, `Terraform/load-balancer/providers.tf`).
- Inconsistent: the legacy FAKE launchers pin different FAKE versions (`Build/fake.cmd` uses 4.57.4; `Build/fake.5.cmd` uses 5.2.0). Choose the intended launcher only after confirming the corresponding build definition/tooling.

## Configuration guide

| Setting | Source | Required | Purpose |
|---|---|---|---|
| `RotateKey` | ACR-1956 command-line parameter | Yes for a run | Selects `Primary`, `Secondary`, or `All` APIM subscription keys. |
| `OutputRoot` | ACR-1956 command-line parameter | No | Selects the parent directory for timestamped reports; defaults to `reports` beside the script. |
| `location`, `load_balancer_name`, `resource_group_name`, `idle_timeout_in_minutes`, `public_ip_name_load_balancer`, `network_interface_name_1`, `network_interface_name_2` | Terraform input variables | Yes; no defaults declared | Load-balancer deployment inputs. |
| `azure_subscription_id`, `azure_subscription_tenant_id`, `service_principal_appid`, `service_principal_password` | Terraform input variables/provider configuration | Yes; no defaults declared | Azure provider authentication and subscription selection. Do not store secret values in tracked files. |
| `-WhatIf` | ACR-1956 common PowerShell parameter | No | Simulates the key-regeneration action; authentication, inventory, approvals, and reporting still run (evidence: script help). |

<!-- inferred: the table presents the declared Terraform variables as required because no defaults appear in their declarations; deployment-time value sources are not specified by the repository. -->

## CI/CD summary

<!-- inferred: no CI/CD configuration was found among the repository files inspected. -->
| Pipeline | Trigger | Jobs | Deploys to |
|---|---|---|---|
| None found | — | — | — |

The `Build/` directory contains local FAKE bootstrap launchers, not a checked-in pipeline definition. `build.fsx` is referenced by these launchers but was not found in the repository.

<!--
Inference register:
1. The repository is a collection of independent infrastructure assets and tools without one shared runtime entry point.
2. The architecture diagram summarizes observed directory groups rather than a verified runtime dependency graph.
3. Module roles are grouped from structure and definitions; no project manifest ties them together.
4. No CI/CD configuration was found in the inspected repository files.
5. Terraform deployment-time variable sources are not specified; required status is based on the absence of defaults.
6. The FAKE build launchers cannot be confirmed end-to-end because their referenced build.fsx was not found.
-->
