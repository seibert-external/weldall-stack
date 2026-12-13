# Weldall stack

Installs Weldall and its parts, such as the registry and the model app, in a customer's cloud. Today it holds the Terraform module for the Weldall server on Google Cloud.

| Path | Content |
|---|---|
| `terraform/weldall-server/` | Terraform module for the Weldall server on Google Cloud, with its own README |
| `terraform/weldall/` | An environment that uses the module; values go into `terraform.tfvars`, steps run through `run.sh` |
| `docs/archive/` | Plan and run logs from building the module (German), kept for reference |
