// Prints fresh secrets for Weldall as .env lines. Run by setup.sh; never print its output.
const { generateKeyPairSync, randomBytes, randomUUID } = require("node:crypto");
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const jwk = (key) => JSON.stringify(key.export({ format: "jwk" }));
const env = {
  POSTGRES_PASSWORD: randomBytes(32).toString("hex"),
  BETTER_AUTH_SECRET: randomBytes(32).toString("base64url"),
  WELDALL_SETUP_TOKEN: randomBytes(32).toString("base64url"),
  WELDALL_CREDENTIAL_ENCRYPTION_KEY: randomBytes(32).toString("base64"),
  WELDALL_CONNECTOR_KEK: randomBytes(32).toString("base64"),
  WELDALL_SIGNING_PRIVATE_JWK: jwk(privateKey),
  WELDALL_SIGNING_PUBLIC_JWK: jwk(publicKey),
  WELDALL_SIGNING_KID: randomUUID(),
};
for (const [name, value] of Object.entries(env)) console.log(`${name}='${value}'`);
