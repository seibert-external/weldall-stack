// Prints fresh secrets for artifacts as .env lines, then ---, then its registration for
// Weldall with public keys only. Run by setup-artifacts.sh; never print its output.
const { generateKeyPairSync, randomBytes } = require("node:crypto");
const pair = () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  return [privateKey, publicKey].map((key) => key.export({ format: "jwk" }));
};
const [signingPrivate, signingPublic] = pair();
const [machinePrivate, machinePublic] = pair();
const env = {
  ARTIFACTS_SIGNING_PRIVATE_JWK: JSON.stringify(signingPrivate),
  ARTIFACTS_SIGNING_PUBLIC_JWK: JSON.stringify(signingPublic),
  WELDALL_MACHINE_PRIVATE_JWK: JSON.stringify(machinePrivate),
  WELDALL_MACHINE_PUBLIC_JWK: JSON.stringify(machinePublic),
  ARTIFACTS_VIEW_TOKEN_SECRET: randomBytes(32).toString("base64"),
  ARTIFACTS_LOG_SUBJECT_KEY: randomBytes(32).toString("base64"),
  ARTIFACTS_DATABASE_KEY: randomBytes(32).toString("base64"),
};
for (const [name, value] of Object.entries(env)) console.log(`${name}='${value}'`);
const url = `https://${process.env.DOMAIN}`;
console.log(`---
# Artifacts as a resource of Weldall, and the machine client it checks people's scopes
# and groups with.
scopes:
  artifacts_read:
    key: artifacts:read
    description: Find and open artifacts
  artifacts_write:
    key: artifacts:write
    description: Create artifacts and change your own
  artifacts_publish:
    key: artifacts:publish
    description: Share artifacts with groups of the company directory
  artifacts_link:
    key: artifacts:link
    description: Share artifacts through an open link

resources:
  artifacts:
    # The names of the skills start with this key.
    key: artifacts
    name: Artifacts
    resourceIdentifier: ${url}/api/agent
    authorizationServer: ${url}
    downstreamClientId: weldall-cli-at-artifacts
    enabled: true
    skillDiscoveryEnabled: true
    requestPrefixes:
      - ${url}/api/agent
      - ${url}/api/mcp
    scopes:
      - artifacts:read
      - artifacts:write
      - artifacts:publish
      - artifacts:link

machines:
  artifacts_machine:
    clientId: artifacts-machine
    name: Artifacts
    enabled: true
    publicKeys:
      artifacts-machine-1:
        kty: ${machinePublic.kty}
        alg: ES256
        use: sig
        crv: ${machinePublic.crv}
        x: "${machinePublic.x}"
        y: "${machinePublic.y}"
    resources:
      - artifacts
    scopes:
      - weldall:subject-scopes-check
      - weldall:groups-list
      - weldall:groups-check`);
