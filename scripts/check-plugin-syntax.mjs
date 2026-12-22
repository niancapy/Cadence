import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { join } from "node:path";

for (const file of readdirSync("plugins-repo", { recursive: true })) {
  if (file.endsWith(".js")) {
    execFileSync(process.execPath, ["--check", join("plugins-repo", file)], { stdio: "inherit" });
  }
}
