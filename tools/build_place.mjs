// Builds a complete Roblox place from the Luau sources in src/.
//   bun tools/build_place.mjs                       -> TinyBrowser.rbxlx using src/GatewayConfig.luau (local secret config) or the example
//   bun tools/build_place.mjs --example --out TinyBrowser.example.rbxlx -> sanitized place with placeholder config
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const srcDir = join(root, "src");
const args = process.argv.slice(2);
const useExample = args.includes("--example");
const outIdx = args.indexOf("--out");
const outFile = outIdx >= 0 && args[outIdx + 1] ? resolve(process.cwd(), args[outIdx + 1]) : join(root, "TinyBrowser.rbxlx");
const realConfig = join(srcDir, "GatewayConfig.luau");
const exampleConfig = join(srcDir, "GatewayConfig.example.luau");
const configSourceFile = (!useExample && existsSync(realConfig)) ? "GatewayConfig.luau" : "GatewayConfig.example.luau";

let refCounter = 0;
const nextRef = () => "RBX" + (refCounter++);

function cdata(source) {
  return "<![CDATA[" + source.replace(/\]\]>/g, "]]]]><![CDATA[>") + "]]>";
}
function esc(s) {
  return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function scriptItem(className, name, sourceFile) {
  const path = join(srcDir, sourceFile);
  if (!existsSync(path)) throw new Error("Fonte nao encontrada: " + path);
  const source = readFileSync(path, "utf8");
  return [
    '  <Item class="' + className + '" referent="' + nextRef() + '">',
    '    <Properties>',
    '      <string name="Name">' + esc(name) + '</string>',
    '      <ProtectedString name="Source">' + cdata(source) + '</ProtectedString>',
    '    </Properties>',
    '  </Item>',
  ].join("\n");
}

const MODULES = [
  ["Theme", "Theme.luau"],
  ["Net", "Net.luau"],
  ["Media", "Media.luau"],
  ["Renderer", "Renderer.luau"],
  ["TinyJS", "TinyJS.luau"],
  ["StartPage", "StartPage.luau"],
];

const lines = [];
lines.push('<?xml version="1.0" encoding="utf-8"?>');
lines.push('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">');
lines.push('  <External>null</External>');
lines.push('  <External>nil</External>');

// HttpService with HTTP requests enabled (needed to reach the gateway).
lines.push('  <Item class="HttpService" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">HttpService</string>');
lines.push('      <bool name="HttpEnabled">true</bool>');
lines.push('    </Properties>');
lines.push('  </Item>');

// Workspace (the server script creates an invisible floor and disables character auto-loading).
lines.push('  <Item class="Workspace" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">Workspace</string>');
lines.push('      <Ref name="CurrentCamera">null</Ref>');
lines.push('      <float name="FallenPartsDestroyHeight">-500</float>');
lines.push('    </Properties>');
lines.push('  </Item>');

// Server script.
lines.push('  <Item class="ServerScriptService" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">ServerScriptService</string>');
lines.push('      <bool name="LoadStringEnabled">false</bool>');
lines.push('    </Properties>');
lines.push(scriptItem("Script", "TinyBrowserServer", "TinyBrowserServer.luau"));
lines.push(scriptItem("ModuleScript", "GatewayConfig", configSourceFile));
lines.push('  </Item>');

// StarterPlayer > StarterPlayerScripts > TinyBrowser folder.
lines.push('  <Item class="StarterPlayer" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">StarterPlayer</string>');
lines.push('    </Properties>');
lines.push('    <Item class="StarterPlayerScripts" referent="' + nextRef() + '">');
lines.push('      <Properties>');
lines.push('        <string name="Name">StarterPlayerScripts</string>');
lines.push('      </Properties>');
lines.push('      <Item class="Folder" referent="' + nextRef() + '">');
lines.push('        <Properties>');
lines.push('          <string name="Name">TinyBrowser</string>');
lines.push('        </Properties>');
for (const [name, file] of MODULES) lines.push(scriptItem("ModuleScript", name, file).split("\n").map((l) => "    " + l).join("\n"));
lines.push(scriptItem("LocalScript", "TinyBrowserClient", "TinyBrowserClient.luau").split("\n").map((l) => "    " + l).join("\n"));
lines.push('      </Item>');
lines.push('    </Item>');
lines.push('  </Item>');

// StarterGui + ReplicatedStorage + Lighting (explicit, even if empty).
lines.push('  <Item class="StarterGui" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">StarterGui</string>');
lines.push('      <bool name="ResetPlayerGuiOnSpawn">true</bool>');
lines.push('    </Properties>');
lines.push('  </Item>');
lines.push('  <Item class="ReplicatedStorage" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">ReplicatedStorage</string>');
lines.push('    </Properties>');
lines.push('  </Item>');
lines.push('  <Item class="Lighting" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">Lighting</string>');
lines.push('    </Properties>');
lines.push('  </Item>');
lines.push('  <Item class="SoundService" referent="' + nextRef() + '">');
lines.push('    <Properties>');
lines.push('      <string name="Name">SoundService</string>');
lines.push('    </Properties>');
lines.push('  </Item>');
lines.push('</roblox>');

writeFileSync(outFile, lines.join("\n"), "utf8");
console.log("Gerado " + outFile + " (" + lines.length + " linhas, " + Buffer.byteLength(lines.join("\n")) + " bytes, config: " + configSourceFile + ")");
