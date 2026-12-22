import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { join } from "node:path";

for (const root of ["plugins-repo", "plugins"]) {
  for (const file of readdirSync(root, { recursive: true })) {
    if (file.endsWith(".js")) {
      execFileSync(process.execPath, ["--check", join(root, file)], { stdio: "inherit" });
    }
  }
}
