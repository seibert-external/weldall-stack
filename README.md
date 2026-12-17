# Weldall stack

Installs Weldall and its parts, such as the registry and the model app, in a customer's cloud. Today it holds Terraform for Google Cloud, Docker Compose for the Weldall server alone on one server and, per stack version, a manifest of the image versions that belong together.

| Path | Content |
|---|---|
| `terraform/weldall-stack/` | Terraform module for Weldall, registry and model app from one manifest, with the steps from zero in its README |
| `terraform/weldall-server/` | Terraform module for the Weldall server alone, used by `weldall-stack`, with its own README |
| `terraform/weldall/` | An environment that uses `weldall-stack`; values go into `terraform.tfvars`, steps run through `run.sh` |
| `compose/weldall-server/` | The Weldall server alone on one Linux server, with steps a coding agent can follow |
| `docs/microsoft-365.md` | Connect Microsoft 365, on any installation |
| `docs/google-workspace.md` | Connect Google Workspace, on any installation |
| `manifest/` | One release manifest per stack version, how candidates are made and tested |
