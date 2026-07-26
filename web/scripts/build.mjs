import { cp, mkdir, readFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const output = resolve(root, "dist");
const required = ["index.html", "styles.css", "app.js"];

await mkdir(output, { recursive: true });
for (const filename of required) {
  const source = resolve(root, filename);
  await readFile(source);
  await cp(source, resolve(output, filename));
}
console.log(`Built ${required.length} web assets in ${output}`);
