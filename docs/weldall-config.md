# Weldall configuration as code

Who may do what, the connectors and the settings of the clients are kept as YAML in a private git repository and applied with the Weldall CLI. Set this up right after the first administrator can sign in, before you connect other systems. It works the same on every installation. Reference: [Infrastructure as code](https://docs.weldall.ai/infrastructure-as-code/).

The CLI runs on a computer, not on the server, and signs in with a key instead of a person. A Weldall administrator registers that key once; whoever sets up Weldall afterwards needs no account at the company. Not in YAML: secrets, the server's own settings and people's personal connections.

## For a coding agent

- The key can change everything below, including who is an administrator. Never print `private.jwk` or copy it into the repository or the chat.
- The plan names only the objects, not what changes in them. Before every `up`, show the person the plan together with the changes in the YAML (`git diff`, new files in full), and say in plain words who becomes an administrator (`weldall:administer`) and what changes in the client policy. Run `./iac.sh up --yes` only after their approval. Without a terminal, `up` needs `--yes`.
- Removing something from the YAML deletes it in Weldall. Say so when a plan contains `delete`.

## 1. Key for the CLI

On your computer, with Node.js 22.15 or newer, in a folder outside any repository. `example` is the name of the configuration repository from step 2:

```sh
mkdir -p ~/.weldall-iac/example && cd ~/.weldall-iac/example
node -e '
  const { generateKeyPairSync } = require("node:crypto");
  const { writeFileSync } = require("node:fs");
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  writeFileSync("private.jwk", JSON.stringify(privateKey.export({ format: "jwk" })), { mode: 0o600, flag: "wx" });
  writeFileSync("public.jwk", JSON.stringify(publicKey.export({ format: "jwk" })));'
```

**Person, as Weldall administrator:** under **Administration > Machine clients > Register machine**, enter the client ID `iac`, a name, the key ID `iac-1`, the content of `public.jwk` and the scope `weldall:iac`. Store both files in the password manager. To withdraw the access later, disable this machine client.

## 2. Repository

Install the CLI in the version of your [stack manifest](../manifest/README.md) (`cli`) and create one repository per Weldall. `STACK` is your checkout of this repository:

```sh
npm install --global @weldall/cli@X.Y.Z
mkdir example && cd example && git init
weldall init --name example --issuer https://weldall.example.com
cp STACK/templates/weldall-config/iac.sh .
cp STACK/templates/weldall-config/access.yml weldall/
cat STACK/templates/weldall-config/client.yml >> weldall.yml
```

`iac.sh` runs the CLI with the key from `~/.weldall-iac/<folder name>`; `WELDALL_IAC_KEYS` names another folder.

- `weldall/access.yml`: the people who may sign in. Replace the example with their addresses, in lowercase. Leave the first administrator out, who can sign in already.
- `cli` in `weldall.yml`: the logo and the default settings of the clients. This replaces what is set under Administration; if something is set there already, carry it over first.
  **Person:** decide whether to turn on the sandbox, which is off in the template. It keeps the agent's shell and file tools inside the chat's project folder. Where a computer does not support it, such as Linux or Windows 10, the agent then has no shell.

**Person:** create an empty private repository in your git hosting and add it as `origin`.

## 3. Apply

```sh
./iac.sh plan
./iac.sh up
git add -A && git commit -m "Set up Weldall" && git push -u origin HEAD
```

On a new Weldall the plan updates `cli.default` and creates one `emailAssignment` per person. A second `./iac.sh plan` says `No changes.` Commit after every `up`, including `weldall.lock.yml`, which maps the YAML to the objects in Weldall and holds no secrets.

For every later change: edit the YAML, plan, approval, up, commit.

**Already created by hand?** Then the plan says `already exists; import it explicitly`. Remove your declaration, including a section or file that is empty afterwards, and import the object; the import writes its YAML to `weldall/imports/` and changes nothing in Weldall:

```sh
./iac.sh import emailAssignment alice@example.com --as emailAssignment.alice
```

Objects that are not in the YAML stay untouched, for example the first administrator. Changes made under Administration to objects that are in the YAML are reset by the next `up`.

## 4. Groups, skills and clients

After the first connector works:

- **Groups instead of single people:** Weldall can give rights to Entra ID groups. This needs a third app registration and is described in [Grant scopes to Entra ID groups](https://docs.weldall.ai/entra-id/#grant-scopes-to-entra-id-groups). Declare the provider with `enabled: false`, enter the secret under **Administration > Group providers**, then set `enabled: true` and apply again.
- **Skills** tell the agent how to do a task, for example which mail folder to use. Declare them in a file of their own, see the `skills` example in [Infrastructure as code](https://docs.weldall.ai/infrastructure-as-code/) and [What is a skill?](https://docs.weldall.ai/skill-classification/).
- **Clients:** everyone who installs the Weldall client needs `weldall:login` and at least the version `client-minimum` of the stack manifest. At its first start the client asks for the address of your Weldall. Other settings, such as confirming every change, are fields of the [client policy](https://docs.weldall.ai/infrastructure-as-code/#client-policy).

## Tested

Locally, with Weldall 0.22.1 and CLI 0.34.0: the key, the repository, plan, up, a second plan without changes, the Microsoft 365 connector as YAML up to the step before its secret, and the import of an existing connector and person. Registering the machine client and entering a connector secret in the browser, followed by `enabled: true`, worked too, with placeholder values. Not tested yet: a real Microsoft login, groups, skills and a client with these settings.
