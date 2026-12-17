// Prints fresh secrets for the model app as .env lines, then ---, then its registration for
// Weldall with public keys only. Run by setup-model-app.sh; never print its output.
const { generateKeyPairSync, randomBytes } = require("node:crypto");
const pair = () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  return [privateKey, publicKey].map((key) => key.export({ format: "jwk" }));
};
const [signingPrivate, signingPublic] = pair();
const [machinePrivate, machinePublic] = pair();
const env = {
  MODEL_APP_SIGNING_PRIVATE_JWK: JSON.stringify(signingPrivate),
  MODEL_APP_SIGNING_PUBLIC_JWK: JSON.stringify(signingPublic),
  WELDALL_MACHINE_PRIVATE_JWK: JSON.stringify(machinePrivate),
  WELDALL_MACHINE_PUBLIC_JWK: JSON.stringify(machinePublic),
  MODEL_APP_CREDENTIAL_KEY: randomBytes(32).toString("base64"),
};
for (const [name, value] of Object.entries(env)) console.log(`${name}='${value}'`);
const url = `https://${process.env.DOMAIN}`;
console.log(`---
# The model app as a resource of Weldall, and its machine client.
scopes:
  model_app_use:
    key: model-app:use
    description: Use the model app

resources:
  model_app:
    key: model-app
    name: Model app
    resourceIdentifier: ${url}/api
    authorizationServer: ${url}
    downstreamClientId: weldall-cli-at-model-app
    enabled: true
    skillDiscoveryEnabled: false
    requestPrefixes:
      - ${url}/api
    scopes:
      - model-app:use
      # The model app asks Weldall whether a person still holds weldall:login; Weldall
      # answers only for scopes attached to the resource.
      - weldall:login

machines:
  model_app:
    clientId: model-app
    name: Model app
    enabled: true
    publicKeys:
      model-app-machine-1:
        kty: ${machinePublic.kty}
        alg: ES256
        use: sig
        crv: ${machinePublic.crv}
        x: "${machinePublic.x}"
        y: "${machinePublic.y}"
    resources:
      - model-app
    scopes:
      - weldall:subject-scopes-check`);
