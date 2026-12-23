<div align="center">

<img src="docs/logo.png" width="112" alt="Lynkei logo" />

# Lynkei

**See, change and replay every API call your app makes: iOS, Android and the web.**<br/>
An open-source, Charles-class HTTP(S) debugging proxy for mobile and web developers: native Mac app, Rust engine, built-in MCP server for AI agents.

[![Download](https://img.shields.io/badge/Download-v0.4.6-6366f1?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/jaintvn/lynkei/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple)
![Apple Silicon + Intel](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-supported-111827?style=for-the-badge)
![Rust](https://img.shields.io/badge/Rust-engine-b7410e?style=for-the-badge&logo=rust&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Mac%20app-f05138?style=for-the-badge&logo=swift&logoColor=white)
![MCP](https://img.shields.io/badge/MCP-agent%20ready-10b981?style=for-the-badge)
[![License](https://img.shields.io/badge/License-Apache%202.0-2563eb?style=for-the-badge)](LICENSE)

### 🌐 [**Website and tutorials: jaintvn.github.io/lynkei**](https://jaintvn.github.io/lynkei/)

[**Download**](#-download) · [**Features**](#-everything-lynkei-does) · [**Connect an AI agent**](#-connect-an-ai-agent) · [**Quick start**](#-quick-start) · [**Full guide**](docs/GUIDE.md)

<br/>

<img src="docs/screenshots/traffic.jpg" alt="Lynkei Traffic screen with an iPhone simulator and an Android emulator connected" width="920" />

<sub>Traffic from an iOS Simulator and an Android emulator, captured live. GraphQL operations are split into their own endpoints.</sub>

</div>

---

## ✨ Why Lynkei

|  |  |
|---|---|
| 🔌 **One-click device setup** | Pick a booted iOS Simulator, Android emulator or USB phone. Lynkei sets the proxy *and* installs the certificate, then tells you when traffic arrives. |
| 🌐 **Web apps in one click** | Open Chrome, Brave or Edge in its own window, already going through Lynkei and trusting it. `localhost` dev servers included; your usual browser, the keychain and the Mac's settings are not touched. |
| 🔐 **Decrypts HTTPS** | HTTP/1.1, HTTP/2, h2c, WebSockets and TLS interception, with plain-language reasons when an app pins its certificate. |
| 🧰 **Change traffic, don't just watch it** | Breakpoints, mock responses, rewrite rules, DNS spoofing, throttling and more, all from a right-click. |
| 🧠 **Understands your API** | GraphQL operations, gRPC calls (no `.proto` needed) and analytics events (GA4, Segment, Amplitude, Mixpanel, AppsFlyer) are decoded for you. |
| 🔬 **Compare two builds** | Record the same flow on the old and the new build and see what changed: calls that now fail, fields that disappeared, slower or bigger responses. Also from the command line, for CI. |
| 🎬 **Scenarios** | Record a flow once, then replay it offline as mock rules: demos and UI tests that need no server, the same files for the app, the command line and AI agents. |
| 🤖 **Built for AI agents** | A bundled MCP server lets Claude Code, Cursor or any MCP client connect a device, read traffic and add rules. |
| 🌗 **Light and dark** | A theme made for each, the Dynamic Island included. Pick System, Light or Dark in Settings (⌘,). |
| 🪶 **Native and fast** | A Rust engine under a SwiftUI app. Crash-safe: your Mac's proxy settings are restored even if Lynkei dies. |

---

<div align="center">
<img src="docs/screenshots/traffic-light.png" alt="Lynkei in the light theme: the traffic list with a failing checkout call open in the inspector" width="920" />
<br/><sub>The same app in the light theme. Press <b>⌘,</b> to choose System, Light or Dark; System follows your Mac.</sub>
</div>

---

## 📥 Download

Grab the build for your Mac from the [latest release](https://github.com/jaintvn/lynkei/releases):

| Mac | File |
|---|---|
| Apple Silicon (M1 and later) | `Lynkei-mac-apple-silicon.zip` |
| Intel | `Lynkei-mac-intel.zip` |

> [!NOTE]
> The builds are not notarized yet. If macOS blocks the app, unzip it and run `xattr -dr com.apple.quarantine Lynkei.app`, or use *System Settings → Privacy & Security → Open Anyway*. Downloading with `gh release download` or `curl` avoids the block.

> [!TIP]
> **Zero setup with an AI assistant.** Add the [Lynkei skill](skills/lynkei/SKILL.md) and just ask: *"Set up Lynkei and connect my iPhone simulator."* The assistant downloads the right build for your Mac (after asking you), installs it, adds the MCP server and connects the device. For Claude Code: `mkdir -p ~/.claude/skills && cp -R skills/lynkei ~/.claude/skills/`. More in [Connect an AI agent](#-connect-an-ai-agent).

---

## 🚀 Quick start

1. **Open Lynkei** (or let the [skill](skills/lynkei/SKILL.md) install and open it). It starts a proxy on `127.0.0.1:8888` and creates its own certificate authority.
2. Click **Connect device**. Booted simulators and emulators show up as cards; press **Connect**. Working on a web app? Press **Open** on the *Web browser* card instead.
3. Use your app or site. Calls appear live, with headers, bodies, timing and the rules that touched them.

<div align="center">
<img src="docs/screenshots/connect.jpg" alt="Connect a device: iOS Simulator and Android emulator with proxy, certificate and traffic checks" width="860" />
<br/><sub>Each device card ticks off <b>Proxy → Certificate trusted → Traffic seen</b>, and explains anything it can't do (here, an emulator without root).</sub>
</div>

---

## 🔭 Everything Lynkei does

### 📡 Capture and inspect

<div align="center">
<img src="docs/screenshots/inspector.jpg" alt="Inspector showing a decrypted JSON response" width="860" />
</div>

- **Compare two builds.** *More → Compare two builds…* (or `lynkei compare before.lynkei after.lynkei`) lines up two captures of the same flow and shows what changed: calls that now fail, JSON fields that disappeared or changed type, new or dropped endpoints, slower or bigger responses, calls made more often. It compares what the server does, never the data, so different accounts and timestamps don't show up as differences. Match by path only to compare staging with production. The screen lists the sessions you saved or opened lately, so there's rarely a file dialog.
- **Live traffic list** with status, method, type badge, host, device, duration bar and size. Filter by status class, method, content type, device or API version, or group calls by endpoint.
- **Resizable panels.** Drag the sidebar and inspector edges to give long endpoints room; the table adapts its columns as you resize.
- **Inspector** with *Overview, Request, Response, Timing* and *Logs* tabs, a full-size body viewer (pretty JSON, search, edit, field view) and one-click **Copy cURL**.
- **Image previews.** PNG, JPEG, GIF, WebP and SVG responses are drawn in the response body, with copy and save.
- **Search language:** `status:5xx host:api path:/v2/* duration:>800ms size:>1MB body:"out of stock" header:x-app-version=3.4 state:failed app:AcmeShop`. Bare words match URLs, headers and bodies. Prefix `-` to negate.
- **Searchable history** stored in SQLite with full-text search, so yesterday's session is still there.
- **Favourites** for the endpoints you watch most.
- **HAR import and export** (HAR 1.2), compatible with browsers and Charles.
- **Compose and Repeat:** write a request or resend a captured one, edited, up to 200 times, one by one or all at once. Great for retry and race checks.

### 📊 Dashboard and endpoints

<div align="center">
<img src="docs/screenshots/dashboard.jpg" alt="Dashboard with requests per second, error rate, p95 latency and failing endpoints" width="860" />
</div>

- **Dashboard:** requests per second, error rate, p95 latency, data transferred, failing and slowest endpoints, top hosts and a live feed. Scope it to one device or app.
- **Endpoints view:** IDs fold automatically (`/users/8231` → `/users/{id}`). Sort by *most failing, slowest, most called* or *largest*, with p50, p95, average size and a 15-minute sparkline.

<div align="center">
<img src="docs/screenshots/endpoints.jpg" alt="Endpoints view with error rate and latency per endpoint" width="860" />
</div>

### 🧬 Understands your protocols

<div align="center">
<img src="docs/screenshots/graphql.jpg" alt="GraphQL tab showing the query and variables of a GetProducts operation" width="860" />
</div>

- **GraphQL:** every operation becomes its own endpoint (`POST /graphql · GetProducts`), batches are split, persisted queries are recognised, and a *GraphQL* tab shows the query and variables.
- **gRPC:** calls show as `Service/Method` with their status. Messages are decoded **without a `.proto` file**, as JSON keyed by field number.
- **Analytics events:** calls to Google Analytics 4, Segment, Amplitude, Mixpanel and AppsFlyer get an *Events* tab with event names, user and properties.
- **WebSockets:** frames are recorded in both directions.
- **Device logs:** with a simulator or Android device attached, the *Logs* tab shows what the app logged around the call (`simctl log stream` and `adb logcat`). Lines are matched to the app by bundle id or package, lined up with your Mac's clock even if the phone's is off, and can be narrowed to errors and warnings; the error count is shown at the top.

### 🛠 Change traffic

<div align="center">
<img src="docs/screenshots/rules.jpg" alt="Rule builder with Modify, Mock, Redirect, Pause, Block and Slow network" width="860" />
</div>

Right-click any call to add a rule, or build one in **Rules**. Everything is a plain `rules.yaml`, so it also works from the CLI and API.

| Rule | What it does |
|---|---|
| ⏸ **Breakpoints** | Hold a matching request and/or response, edit status, headers or body, then *Resume* or *Abort*. A forgotten one is released after 5 minutes. |
| 🎭 **Map local (Mock)** | Answer from a file, or reuse a recorded response. No server needed. |
| 🔀 **Map remote (Redirect)** | Send a host to another, such as staging. |
| ✏️ **Rewrite** | Set or remove headers, edit JSON fields, replace text (plain or regex) or the whole body, change the status, delay the reply. Point-and-click, like Charles' Rewrite. |
| 🌐 **DNS spoofing** | Connect to another address while the app still sees the original host, so certificates and `Host` headers stay intact. |
| 🐢 **Throttle** | 3G, Edge, LTE, lossy LTE, high latency or offline, per rule or globally. |
| ⛔ **Block** | Fail any host or path. |

Each request row shows a badge per rule that touched it, and the inspector lists every rule that fits that endpoint with its on/off switch. A **live preview** shows how many recent requests a rule would match and a before/after diff.

### 🎬 Scenarios

Record a flow once (*Rules → Scenarios → Record*), then **replay it offline** for demos and UI tests. Replays answer from the recording as mock rules, with no server. The same files are used by the MCP server.

### 🤝 Share a session

*File → Share Session…* (⇧⌘S) saves the calls in the list, and optionally your rules, scenarios and nearby logs, into one `.lynkei` file. Authorization, Cookie and API-key headers are hidden by default. A teammate double-clicks the file and sees everything.

### 🏝 The notch island

A small pill hugging the notch (a floating pill on Macs without one) shows request rate, held breakpoints and new failures. Expand it to see the latest calls, connect or disconnect devices, toggle **SSL decrypt**, pick a **throttle** preset or flip whole rule kinds on and off. When a breakpoint holds a call, it opens by itself with **Continue**, **Edit…** and **Abort**. It also warns about **certificate pinning**, **failure spikes** and **disconnected devices**.

### 🔌 Per-device control

- **A proxy switch on every connected device.** *Send traffic through Lynkei* turns a device's proxy off (it goes straight to the internet, certificate and connection kept) and back on in a second. Handy when something misbehaves and you want to know whether the proxy is the cause.
- **Honest status.** The Proxy and Traffic rows check the device's real proxy setting, so a proxy cleared by hand, or lost after a restart, is shown instead of a green "connected". Also available as `lynkei devices proxy <id> on|off` and the `set_device_proxy` MCP tool.

### 🌐 Web apps in a browser

<div align="center">
<img src="docs/screenshots/browser.jpg" alt="The Connect screen: the Lynkei certificate card and the Web browser card with a start page field and an Open Brave button" width="860" />
<br/><sub>The <b>Web browser</b> card sits next to the certificate under <b>This Mac</b>. Press Open and the new window is already going through Lynkei.</sub>
</div>


- **A browser just for Lynkei.** On the Connect screen, the *Web browser* card opens Chrome, Brave, Edge, Chromium or Vivaldi in a separate window with its own profile. It sends everything through Lynkei, `localhost` dev servers included, and trusts Lynkei's certificate in that profile only (by the hash of its key), so nothing is installed in the keychain and the Mac's proxy stays off. Give it an optional start page (`localhost:3000`) or leave it empty. Also in the toolbar's device menu.
- **Your own browser is untouched.** Logins in that profile are kept between launches; *Reset profile* clears them. Safari can't be given its own proxy, so use one of the browsers above, or turn on the Mac proxy.

### 🔒 Certificates, made painless

- **Install on this Mac** from the Connect screen (adds Lynkei's root to your login keychain), or *Help → Install Lynkei Certificate on This Mac…*.
- **Android over Wi-Fi:** scan a QR code, which opens a page with the certificate and the exact proxy settings. *No cable? Pair with adb* uses Wireless debugging.
- **iPhone over Wi-Fi:** scan a QR code. Wired iPhones are listed too.
- **Plain-language TLS help:** when an app rejects Lynkei's certificate (pinning, or a user CA it ignores), the row says so and the banner explains what to do. Apps that can't be decrypted are tunnelled untouched, so they keep working.
- **Works behind company security gateways.** Lynkei trusts the certificates your Mac trusts, so sites re-signed by a corporate TLS gateway no longer fail with `invalid peer certificate: UnknownIssuer`.
- **Live Mac proxy status:** warns when a VPN or company profile switches your Mac's proxy off, with a button to turn it back on.

---

## 🤖 Connect an AI agent

Lynkei runs an [MCP](https://modelcontextprotocol.io) server inside the app, at a **fixed local address**. Add it to any AI agent once and it keeps working: it is `127.0.0.1`, so Wi-Fi, VPN and IP changes never matter. The agent sees exactly what you see in the app (live traffic, rules, devices, held requests) and can connect a simulator, search and replay calls, add mocks and rewrite rules, and release breakpoints.

<div align="center">
<img src="docs/screenshots/agents.jpg" alt="Connect an AI agent: the fixed local MCP address, a copy button and the JSON to paste" width="760" />
</div>

**1. Add the server to your agent.** Open **Help → Connect AI Agent…**, copy the address, and add it in your agent's MCP settings as an HTTP server. Or paste this:

```json
{ "mcpServers": { "lynkei": { "url": "http://127.0.0.1:8890/mcp" } } }
```

**2. Restart the agent.** Agents read their MCP list when they start.

**3. Ask.**

> *"Use Lynkei to connect my iPhone simulator, then tell me which requests are failing and why."*
> *"Mock `/v2/products` with an empty list and check the app shows its empty state."*
> *"What are the slowest endpoints in the last 10 minutes?"*

**Good to know**
- It starts with the app (switch it off in the same sheet) and only answers requests from this Mac. Web pages in your browser are refused.
- If something else already uses port `8890`, the sheet says so and lets you pick another port; update your agent once.
- Agents work while Lynkei is open. Close the app and they simply can't connect until you reopen it; no reconfiguring.
- An agent that only supports local (stdio) servers can bridge with `npx -y mcp-remote http://127.0.0.1:8890/mcp`.

### 🧠 Add the Lynkei skill (zero setup)

A ready-made agent skill in [`skills/lynkei`](skills/lynkei/SKILL.md) teaches an AI assistant to install Lynkei, add the MCP server, connect a simulator or phone and debug failing calls, so you only say what you want. For Claude Code, copy the folder into your skills directory:

```bash
mkdir -p ~/.claude/skills && cp -R skills/lynkei ~/.claude/skills/
```

Then ask: *"Set up Lynkei and find out why my app's login call fails."*

### What agents get

| | |
|---|---|
| **30 tools** | `status`, `list_devices`, `connect_device`, `set_device_proxy`, `compare_captures`, `search_traffic`, `get_transaction`, `add_rule`, `toggle_rule`, `send_request`, `repeat_request`, `list_paused`, `resume_paused`, `record_scenario`, `replay_scenario`, `set_throttle`, `set_ssl_decrypt`, … |
| **Resources** | `lynkei://status`, `rules`, `devices`, `paused`, `traffic` (also `lynkei://traffic?query=status:5xx`) |
| **Prompts** | `debug_failing_endpoint`, `mock_api_offline`, `find_slow_calls` |
| **Safe by default** | `Authorization`, cookies and API-key headers are redacted and bodies left out unless the agent explicitly asks for them. |

For CI or a machine without the app, run the headless engine and the same server: `lynkeid &` then `lynkei-mcp --http`, or point an agent at the `lynkei-mcp` binary (stdio); it starts the engine itself. `lynkei-mcp doctor` checks the setup. Details are in the [guide](docs/GUIDE.md#ai-agents-mcp).

---|---|
| **30 tools** | `status`, `list_devices`, `connect_device`, `set_device_proxy`, `compare_captures`, `search_traffic`, `get_transaction`, `add_rule`, `toggle_rule`, `send_request`, `repeat_request`, `list_paused`, `resume_paused`, `record_scenario`, `replay_scenario`, `set_throttle`, `set_ssl_decrypt`, … |
| **Live resources** | `lynkei://status`, `rules`, `devices`, `paused`, `traffic` (also `lynkei://traffic?query=status:5xx`). Agents can subscribe and are told when a matching call arrives or a request is held. |
| **Prompts** | `debug_failing_endpoint`, `mock_api_offline`, `find_slow_calls` |
| **Safe by default** | `Authorization`, cookies and API-key headers are redacted and bodies left out unless the agent explicitly asks for them. |

Trouble? Run `lynkei-mcp doctor`; it prints the binary, engine and socket it found and starts the engine if needed. Full reference in the [guide](docs/GUIDE.md#ai-agents-mcp).

---

## ⌨️ Command line and daemon

```bash
./target/release/lynkeid                       # proxy on 127.0.0.1:8888 + control API
./target/release/lynkei status
./target/release/lynkei search status:5xx host:api.acme.com 'duration:>800ms'
./target/release/lynkei tail -state:tunneled   # live events
./target/release/lynkei devices connect <id>
./target/release/lynkei devices proxy <id> off   # switch one device's proxy off (and back on)
./target/release/lynkei search --json > build.jsonl
./target/release/lynkei compare before.jsonl after.jsonl   # what changed between two builds; exit 2 if something broke
./target/release/lynkei throttle 3g
./target/release/lynkei breakpoints wait       # block until a call is held
./target/release/lynkei system-proxy on        # restored on exit or crash
```

---

## 🏗 Architecture

```
core/                    Rust workspace, no platform code
  lynkei-proxy/            Proxy engine: TLS MITM, HTTP/1.1 + HTTP/2, WebSocket, streaming capture
  lynkei-model/            Data model, search language, rules format
  lynkei-store/            SQLite + FTS5 traffic history
  lynkei-control/          Control API (JSON-RPC over a Unix socket), system proxy + crash guard
  lynkei-devices/          Find and connect iOS Simulators, Android emulators and USB phones
  lynkei-ffi/              UniFFI boundary to Swift
  lynkei-mcp/              MCP server for AI agents
  lynkeid/, lynkei-cli/    Daemon and command line
apple/Lynkei/            SwiftUI Mac app
```

A Lynkei app for Android and an iOS companion are planned once there is user feedback.

---

## 🧪 Build from source

Needs Xcode 16+ and Rust via rustup.

```bash
scripts/build-apple.sh && scripts/make-mac-app.sh && open apple/Lynkei/build/Lynkei.app
```

```bash
scripts/make-mac-app.sh release arm64      # Apple Silicon only
scripts/make-mac-app.sh release x86_64     # Intel only (run UNIVERSAL=1 scripts/build-apple.sh first)
scripts/check.sh                           # fmt, clippy, tests and the Apple build, locally
```

**Try it with your own app:** run it in the iOS Simulator or an Android emulator, press **Connect** on the Connect screen and use the app. Calls show up immediately.

---

## 📚 Learn more

- **[Full guide](docs/GUIDE.md):** rule syntax, breakpoints from a terminal, rewrite sheet, search language and the MCP reference.

## 📄 License

Lynkei is licensed under the [Apache License 2.0](LICENSE). Copyright 2026 Jayanth VN.

<div align="center"><sub>Made for people who are tired of guessing what their app sends.</sub></div>
