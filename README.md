# Weldall stack

Installs Weldall and its parts, such as the registry and the model app, in a customer's cloud. Today it holds Terraform for Google Cloud, Docker Compose for Weldall and the model app on one server or on Coolify and, per stack version, a manifest of the image versions that belong together.

| Path | Content |
|---|---|
| `terraform/weldall-stack/` | Terraform module for Weldall, registry and model app from one manifest, with the steps from zero in its README |
| `terraform/weldall-server/` | Terraform module for the Weldall server alone, used by `weldall-stack`, with its own README |
| `terraform/weldall/` | An environment that uses `weldall-stack`; values go into `terraform.tfvars`, steps run through `run.sh` |
| `compose/weldall-server/` | Weldall on one Linux server, with steps a coding agent can follow |
| `compose/coolify/` | Weldall and the model app on an existing Coolify |
| `docs/model-app-one-server.md` | Add the model app to that server |
| `docs/artifacts.md` | Add artifacts, the pages, boards and presentations people share, on any installation; from the first stack version that contains it |
| `docs/weldall-config.md` | Keep Weldall's configuration as code, right after the first login, on any installation |
| `templates/weldall-config/` | YAML and a script to start that configuration with |
| `docs/microsoft-365.md` | Connect Microsoft 365, on any installation |
| `docs/google-workspace.md` | Connect Google Workspace, on any installation |
| `manifest/` | One release manifest per stack version, how candidates are made and tested |

## License

[Functional Source License 1.1, Apache 2.0 future license](LICENSE). The files in `templates/` are under the [MIT license](templates/LICENSE).
