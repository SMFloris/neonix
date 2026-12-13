// Home Manager installs missing tools. Neovim can inspect or update the same manifest.
const fs = require("node:fs");
const {join} = require("node:path");
const {execFileSync} = require("node:child_process");

const {stateDir, requests, binaries} = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const updating = process.argv[3] === "--update";
const home = manager => join(stateDir, manager);
const env = {
  ...process.env,
  NPM_CONFIG_PREFIX: home("npm"),
  CARGO_HOME: home("cargo"),
  RUSTUP_HOME: home("rustup"),
  COMPOSER_HOME: home("composer"),
  NUGET_PACKAGES: home("nuget"),
};

function run(manager, args, capture = false) {
  return execFileSync(binaries[manager], args, {
    env, encoding: "utf8",
    // Reserve stdout for the update summary returned to Neovim.
    stdio: capture ? ["ignore", "pipe", "inherit"] : updating ? ["ignore", 2, 2] : "inherit",
  });
}

function readJson(file) {
  try {
    const data = fs.readFileSync(file, "utf8").trim();
    return data ? JSON.parse(data) : undefined;
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
}

function installed(manager, items) {
  const root = home(manager);
  const versions = new Map();
  function record(name, version) {
    if (!versions.has(name)) versions.set(name, []);
    versions.get(name).push(version);
  }
  switch (manager) {
    case "npm":
      for (const {name} of items) {
        const pkg = readJson(join(root, "lib/node_modules", name, "package.json"));
        if (pkg?.name === name && pkg.version) record(name, pkg.version);
      }
      break;
    case "cargo": {
      const metadata = readJson(join(root, ".crates2.json"));
      for (const [id, info] of Object.entries(metadata?.installs ?? {})) {
        const [name, version] = id.split(" ");
        if (info.bins?.every(bin => fs.existsSync(join(root, "bin", bin)))) record(name, version);
      }
      break;
    }
    case "composer": {
      const data = readJson(join(root, "vendor/composer/installed.json"));
      for (const pkg of data?.packages ?? data ?? []) {
        if (fs.existsSync(join(root, "vendor", pkg.name))) record(pkg.name, pkg.version.replace(/^v/, ""));
      }
      break;
    }
    case "nuget":
      // NuGet CLI keeps ID.Version folders side by side, including dependencies.
      for (const dir of fs.existsSync(root) ? fs.readdirSync(root) : []) {
        if (!fs.existsSync(join(root, dir, dir + ".nupkg"))) continue;
        for (const {name} of items) {
          if (dir.toLowerCase().startsWith(name + ".")) {
            const version = dir.slice(name.length + 1);
            if (/^\d+\.\d+\.\d+(?:-[\w.-]+)?$/.test(version)) record(name, version);
          }
        }
      }
      break;
    case "luarocks":
      if (fs.existsSync(root)) {
        const list = run(manager, ["--tree=" + root, "list", "--porcelain"], true);
        for (const line of list.split("\n")) {
          const [name, version, status] = line.split("\t");
          if (status === "installed") record(name, version);
        }
      }
      break;
  }
  return items.map(item => {
    const found = versions.get(item.name) ?? [];
    // NuGet and LuaRocks may retain several versions in one prefix.
    if (found.length > 1) found.sort((a, b) => b.localeCompare(a, "en", { numeric: true }));
    const match = found.find(v => !item.version || v === item.version ||
      (manager === "luarocks" && v.replace(/-\d+$/, "") === item.version));
    return {...item, actual: match ?? found[0] ?? null, satisfied: !!match};
  });
}

function install(manager, missing) {
  const root = home(manager);
  fs.mkdirSync(root, {recursive: true});
  const specs = separator => missing.map(({name, version}) => version ? name + separator + version : name);
  switch (manager) {
    case "npm":
      run(manager, ["install", "--global", "--prefix", root, "--ignore-scripts",
        "--no-audit", "--no-fund", "--", ...(updating ? missing.map(item => item.name + "@latest") : specs("@"))]);
      break;
    case "composer":
      run(manager, ["global", "require", "--no-interaction", "--no-plugins", "--no-scripts", ...specs(":")]);
      break;
    case "cargo":
      for (const {name, version} of missing) {
        run(manager, ["install", "--root", root, ...(version ? ["--version", "=" + version] : []), name]);
      }
      break;
    case "nuget":
      for (const {name, version} of missing) {
        run(manager, ["install", name, "-NonInteractive", "-OutputDirectory", root,
          "-PackageSaveMode", "nupkg", ...(version ? ["-Version", version] : [])]);
      }
      break;
    case "luarocks":
      for (const {name, version} of missing) {
        run(manager, ["--tree=" + root, "install", name, ...(version ? [version] : [])]);
      }
      break;
  }
}

// Keep npm and Composer transactions intact. Other managers install one item
// per command, so the editor can show each verified completion separately.
function plan() {
  const batches = [];
  for (const manager of Object.keys(binaries)) {
    const items = requests.filter(r => r.manager === manager);
    const missing = installed(manager, items).filter(r => updating ? !r.version : !r.satisfied);
    if (manager === "npm" || manager === "composer") {
      if (missing.length) batches.push(missing);
    } else {
      for (const item of missing) batches.push([item]);
    }
  }
  return batches;
}

function installAll() {
  const batches = plan();
  if (!batches.length) {
    if (updating) console.log("No unpinned third-party packages to update");
    return;
  }
  const total = batches.reduce((n, batch) => n + batch.length, 0);
  const file = join(stateDir, "install-progress.json");
  const temp = file + "." + process.pid;
  let completed = 0;
  let changed = 0;
  const failures = [];
  let current;
  function publish(state) {
    // A watcher should never see partially written JSON. Display problems
    // must not prevent a package from installing.
    try {
      const data = {pid: process.pid, state, total, completed, updating, ...current};
      fs.writeFileSync(temp, JSON.stringify(data), {mode: 0o600});
      fs.renameSync(temp, file);
    } catch (error) {
      console.warn("Neonix progress unavailable:", error.message);
    }
  }

  fs.mkdirSync(stateDir, {recursive: true});
  for (const [index, batch] of batches.entries()) {
    const {manager, name} = batch[0];
    current = {manager, name, size: batch.length};
    publish("installing");
    try {
      install(manager, batch);
      // A shared install can also change previously satisfied dependencies.
      const last = batches[index + 1]?.[0].manager !== manager;
      const check = last && !updating ? requests.filter(r => r.manager === manager) : batch;
      const result = installed(manager, check);
      const failed = result.filter(r => !r.satisfied);
      if (failed.length) throw new Error("Unresolved " + manager + " packages: " + failed.map(r => r.name).join(", "));
      if (updating) changed += result.filter((item, i) => item.actual !== batch[i].actual).length;
      completed += batch.length;
    } catch (error) {
      if (!updating) {
        publish("failed");
        throw error;
      }
      failures.push(current);
      console.error(error.message);
    }
  }
  if (failures.length) {
    current = failures[0];
    publish("failed");
    console.log("Update failed for " + failures.map(f => f.manager + "." + f.name +
      (f.size > 1 ? " +" + (f.size - 1) : "")).join(", "));
    process.exitCode = 1;
  } else {
    publish("done");
    if (updating) console.log("Checked " + total + " · Updated " + changed);
  }
}

if (process.argv[3] === "--status") {
  const status = {};
  for (const manager of Object.keys(binaries)) {
    const items = requests.filter(r => r.manager === manager);
    for (const item of installed(manager, items)) status[manager + "." + item.name] = item;
  }
  console.log(JSON.stringify(status));
} else {
  installAll();
}
