import { build } from "esbuild";
import { copyFile } from "node:fs/promises";
await build({
  entryPoints: ["web/main.jsx"],
  bundle: true,
  minify: true,
  outdir: "dist",
  loader: { ".woff2": "file", ".woff": "file" },
});
await copyFile("web/index.html", "dist/index.html");
