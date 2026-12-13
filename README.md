# Weldall stack

Installs Weldall and its parts, such as the registry and the model app, in a customer's cloud. Today it holds the Terraform module for the Weldall server on Google Cloud and, per stack version, a manifest of the image versions that belong together.

| Path | Content |
|---|---|
| `terraform/weldall-server/` | Terraform module for the Weldall server on Google Cloud, with its own README |
| `terraform/weldall/` | An environment that uses the module; values go into `terraform.tfvars`, steps run through `run.sh` |
| `manifest/` | One release manifest per stack version, how candidates are made and tested |
