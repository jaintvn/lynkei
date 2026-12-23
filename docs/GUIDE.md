# Lynkei guide: rules, CLI, MCP and every feature in detail

An open-source, Charles-class HTTP(S) debugging proxy for iOS and Android developers. A shared Rust engine (`core/`) is used by a SwiftUI Mac app. A Lynkei app for Android is planned once there is user feedback.

**Status: P1 complete.** Every feature below is in place and has been checked on macOS:

- HTTP/1.1, HTTP/2 and h2c, decrypted HTTPS and WebSockets.
- Streaming capture.
- Searchable history.
- A rules format.
- A daemon with a control API and CLI.
- Crash-safe system proxy.

## Layout

```
core/                 Rust workspace (no platform code)
  lynkei-model/        Data model, search language (filter.rs), rules format (rules.rs)
  lynkei-proxy/        Proxy engine: listener, TLS MITM, HTTP/1.1 + HTTP/2, WebSocket, streaming capture
  lynkei-netstack/     VPN packets → TCP/UDP streams (Android); uses vendor/ipstack (patched)
  lynkei-store/        SQLite + FTS5 traffic history
  lynkei-control/      Control API (JSON-RPC over a Unix socket), engine, system proxy + guard
  lynkei-devices/      Find and connect iOS Simulators, Android emulators and USB phones
  lynkeid/             The engine daemon
  lynkei-ffi/          UniFFI boundary → Swift and Kotlin
  lynkei-cli/          `lynkei` command-line tool
  lynkei-bench/        Benchmarks against local origins
  vendor/ipstack/     ipstack 1.0.1 with a close-handling fix (see VENDORED.md)
apple/LynkeiKit/       Swift package wrapping the generated bindings + XCFramework
apple/Lynkei/          SwiftUI Mac app
shared/rules-schema/  JSON Schema + example for the rules YAML
scripts/              build-apple.sh, make-mac-app.sh, check.sh
```

## Prerequisites

- Xcode 16+ (Swift 6), Rust via rustup (`brew install rustup && rustup default stable`)

Homebrew's rustup is keg-only, so put it on your PATH:

```bash
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
```

## Run the daemon and CLI

```bash
cd core && cargo build --release -p lynkeid -p lynkei-cli
```

```bash
./target/release/lynkeid          # proxy on 127.0.0.1:8888 + control API
```

In another terminal:

```bash
./target/release/lynkei status
```

```bash
./target/release/lynkei search status:5xx host:api.acmeshop.com 'duration:>800ms'
```

```bash
./target/release/lynkei tail -state:tunneled          # live events
```

```bash
./target/release/lynkei rules check ../shared/rules-schema/example.rules.yaml
```

```bash
./target/release/lynkei system-proxy on       # points this Mac at Lynkei; restored on exit or crash
```

`lynkeid launch-agent --write` installs a launchd agent that keeps it running.

### Search language

```
status:5xx  status:>=400  method:POST  host:acmeshop.com  path:/v2/*  duration:>800ms  size:>1MB
body:"out of stock"  header:x-app-version=3.4  state:failed|tunneled|open  decrypted:true  version:h2
app:AcmeShop  client:192.168.0.5
```

Bare words match the URL, headers and bodies. `app:` matches the app that made the request by name or by bundle id / package (`app:"Acme Shop"`, `app:com.acme.shop`); `client:` is the sender's IP. Put `-` in front of a term to negate it, and quote values that contain spaces.

In the Mac app the search box uses this language, the **App** column shows which program made each request, and the **All apps** menu limits the list to one program, so a Simulator app's calls are not buried under the rest of your Mac's traffic.

### Rules

Rules live in `rules.yaml` in Lynkei's data folder (`rules.set` over the control API, or `lynkei rules push`, applies them live; the Mac app reads the file when it starts). A request's row lists the rules that touched it (`applied_rules`).

```yaml
version: 1
rules:
  - { id: no-ads, kind: block, match: { host: ads.example.com } }
  - id: mock-products
    kind: map_local            # answer from a file next to rules.yaml
    match: { path: /v2/products }
    file: products.json
  - id: flags
    kind: rewrite              # edit the response; quote JSON paths that contain [ ]
    match: { path: /v2/feature-flags }
    actions:
      - set_json: { path: $.flags.new_checkout, value: true }
      - set_status: 200
  - { id: staging, kind: map_remote, match: { host: api.acme.com }, to: "https://staging.acme.com" }
  - { id: slow, kind: throttle, match: { path: /images }, profile: 3g }
```

Applied today: block, map local, map remote, **DNS spoofing** (`kind: dns_spoof`, `match: { host: api.acme.com }`, `to: 127.0.0.1`: Lynkei connects to that address, or looks up that other name, while the app still sees the original host, so `Host` headers and certificates are unchanged; subdomains follow, and it works for tunnelled HTTPS too), rewrite (headers, status, JSON paths, text/regex replace, delay; gzip bodies are decoded) and throttle (latency, rough bandwidth delay from `Content-Length`, loss, offline). **Breakpoints** hold a matching request and/or response (`kind: breakpoint`, `phase: request|response|both`) until you release it. The Mac app opens an editor (status, headers, body); *Resume* sends it as is or with your edits, *Abort* gives the app an error, and a forgotten one is released unchanged after 5 minutes. From a terminal or script (with `lynkeid` running): `lynkei breakpoints wait` blocks until something is held, `lynkei breakpoints show <id>` prints it, then `lynkei breakpoints resume <id> --status 503 --header "X-Debug: 1" --body-file fixed.json` (anything you leave out stays as held) or `lynkei breakpoints abort <id>`. The same calls are `breakpoints.list|wait|resume|abort` on the control API. Not yet: rules on WebSocket or tunneled traffic.

A request row shows a small badge for each rule that touched it, and the inspector's **Rules for this endpoint** box lists every rule that fits that endpoint with its on/off switch (disabled rules are greyed and say "Off — not applied").

In the Mac app, **Rules** (toolbar) lists rules with on/off switches and a YAML editor, and right-clicking a request adds a rule for it: breakpoint, block, send the host to another address, map local (pick or type the path of a file to answer with, or reuse the recorded response, saved under `mocks/`), throttle to 3G, or make it fail.

## AI agents (MCP)

`lynkei-mcp` is a Model Context Protocol server over the same control API the CLI uses. The Mac app serves that API from its own engine and runs `lynkei-mcp --http` on a fixed address, so agents see the app's live state. See the [README](../README.md#-connect-an-ai-agent) for setup. Reference:

- **Address:** `http://127.0.0.1:8890/mcp` (streamable HTTP, JSON replies). Change the port in *Help → Connect AI Agent… → More*. Only loopback connections with a local `Host` and `Origin` are accepted.
- **Where it lives:** `Lynkei.app/Contents/Helpers/lynkei-mcp` (with the headless engine `lynkeid`). The app starts it at launch and stops it on quit.
- **Control socket:** the app answers the control API on `lynkeid.sock` in the data folder (or a short hashed path in the temp folder when that path is too long); `lynkei-mcp` and the `lynkei` CLI attach to it. Proxy start/stop belong to the app: those two calls just report the app's state.
- **Headless:** without the app, `lynkeid` is the engine. A stdio `lynkei-mcp` (what an agent launches with `command`) starts `lynkeid` itself if nothing answers, using port 8888 or the next free one (`LYNKEI_DAEMON` overrides where it looks for `lynkeid`). `lynkei-mcp --http [addr]` serves HTTP for any engine. `lynkei-mcp doctor` checks the setup.
- **Overrides:** `LYNKEI_DATA_DIR`, `--data-dir <dir>`, `--socket <path>`.
- **Tools:** `status`, `proxy_start`, `proxy_stop`, `list_devices`, `connect_device`, `set_device_proxy`, `compare_captures`, `disconnect_device`, `search_traffic`, `get_transaction`, `clear_traffic`, `list_rules`, `add_rule`, `toggle_rule`, `delete_rule`, `get_settings`, `set_ssl_decrypt`, `set_throttle`, `list_paused`, `wait_paused`, `resume_paused`, `abort_paused`, `ca_info`, `send_request` (through Lynkei, optionally many at once), `repeat_request` (resend a captured call, optionally changed), and `record_scenario` / `list_scenarios` / `replay_scenario` / `stop_scenario` / `delete_scenario`.
- **Resources:** `lynkei://status`, `rules`, `devices`, `paused` and `traffic` (also `lynkei://traffic?query=status:5xx`). Subscriptions work over stdio against `lynkeid`; over HTTP agents poll.
- **Prompts:** `debug_failing_endpoint`, `mock_api_offline`, `find_slow_calls`.
- **Safety:** `Authorization`, cookies and API-key headers are redacted, and bodies are left out, unless the call asks for `include_secrets` / `include_bodies`.

## Mac app

```bash
scripts/build-apple.sh && scripts/make-mac-app.sh && open apple/Lynkei/build/Lynkei.app
```

On the Connect screen, the **Android over Wi-Fi** card has a QR code for your phone: it opens a page with the certificate and the exact Wi-Fi proxy settings, and ticks off when the phone's traffic arrives. *No cable? Pair with adb* pairs a phone with Wireless debugging so it shows up like a USB device.

Click **Connect device**. Lynkei finds booted iOS Simulators and Android emulators or USB phones and sets each one up (proxy and certificate) with one click. Each connected device has a **Send traffic through Lynkei** switch: turn it off and the device goes straight to the internet (the certificate stays installed), turn it on to capture again. From a terminal: `lynkei devices proxy <id> on|off`.

**Compare two builds.** Record the same flow on the old build and save it with *File → Share Session…*, record the new build, then open *More → Compare two builds…* (or *Help*), choose the saved file as Before and keep Current traffic as After. Calls are grouped into endpoints (ids in paths folded, GraphQL operations kept apart) and each endpoint is compared by what the server does: statuses, JSON fields and their types, what the app sent, how many calls, how long, how big. Values are never compared. Findings are rated breaking (now failing, a field gone, a type changed, a different response type), warning (slower by over 30% and 100 ms, bigger by over 30% and 2 KB, called twice as often, no longer called) or info. From a terminal: `lynkei compare before.lynkei after.lynkei [--ignore-host] [--all] [--json]` (exit code 2 when something is breaking, so it can gate a build). Each file can be a `.lynkei` session, a HAR file, or the output of `lynkei search --json` (so a script or CI job can record each build with `lynkei search --json > build.jsonl`). The Compare screen lists the sessions you saved or opened lately, so you rarely need the file dialog. For an iPhone on Wi-Fi, scan the QR code on that screen. From a terminal, `lynkei devices connect <id>` does the same.

## Web browser

On the Connect screen, the **Web browser** card opens Chrome, Brave, Edge, Chromium or Vivaldi (whichever are installed) in a separate copy with its own profile, kept in `~/Library/Application Support/Lynkei/Browsers/`. It is started with `--proxy-server=http://127.0.0.1:<port>`, `--proxy-bypass-list=<-loopback>` (so `localhost` goes through Lynkei too), `--disable-quic` (HTTP/3 would go around the proxy) and `--ignore-certificate-errors-spki-list=<hash of Lynkei's CA key>`, which trusts Lynkei in that profile only. Nothing is added to the keychain and the Mac proxy is left alone, so your usual browser keeps working as before. The browser may show a bar saying the command line flag is unsupported; that is expected. *Reset profile* deletes the profile's logins, cookies and cache (close that browser window first). Safari always follows the Mac's proxy, so it cannot get its own; Firefox keeps its own certificate store and is not supported here yet.

## Flutter apps

Dart's `HttpClient` does not read the system proxy, so a Flutter app can run normally and show nothing in Lynkei. In debug builds, send it through Lynkei with `HttpOverrides`:

```dart
class LynkeiOverrides extends HttpOverrides {
  LynkeiOverrides(this.proxy);
  final String proxy; // "127.0.0.1:8888"
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (uri) => 'PROXY $proxy';
}

const lynkeiProxy = String.fromEnvironment('LYNKEI_PROXY');
void main() {
  if (kDebugMode && lynkeiProxy.isNotEmpty) HttpOverrides.global = LynkeiOverrides(lynkeiProxy);
  runApp(const MyApp());
}
```

Run with `flutter run --dart-define=LYNKEI_PROXY=127.0.0.1:8888`. Use `10.0.2.2:8888` for the Android emulator, or the Mac's address and port from the Connect screen for a phone on Wi-Fi. On the iOS Simulator, connecting the simulator already trusts Lynkei's certificate, so this is enough. Where the app reports a certificate error, a debug-only `client.badCertificateCallback = (cert, host, port) => true;` accepts it; never ship that line. Checked with a plain Flutter app on an iPhone Simulator; the Android and Wi-Fi addresses are not tested yet.

## The notch island

A small black pill hugs the notch (a floating pill at top-centre on Macs without one). Beside the notch it shows a pulse with the request rate, how many calls are held at a breakpoint, and a red badge for new failures. Hover or click it to expand: the latest five calls (click one to open it in the main window), the simulators and phones Lynkei can see with a Connect or Disconnect button, Start/Stop, **SSL decrypt** On/Off (off: HTTPS passes through untouched and you see hosts and sizes only), a **Throttle** menu that slows all traffic with a preset (3G, Edge, LTE, lossy LTE, high latency, offline; explicit throttle rules win), and a switch for each kind of rule you have (all rules of that kind on or off together). When a breakpoint holds a request or response, the island opens on its own with **Continue**, **Edit…** and **Abort**. The island also pulses a short notice under the notch for **certificate pinning detected** (an app rejected Lynkei's certificate), a **failure spike** (3 or more failures in 10 seconds) and a **device disconnected** (a connected simulator or phone stopped sending traffic through Lynkei, unless you disconnected it yourself). The menu bar icon chooses *Always*, *Only during activity* or *Off*. If another app already draws in the notch, switch the island to Off or the two will overlap.

From a terminal or script (with `lynkeid` running): `lynkei decrypt on|off` and `lynkei throttle 3g|edge|lte|lte-lossy|high-latency|offline|off` (no argument shows the current setting). Over the control API they are `settings.get` and `settings.set {decrypt?, throttle?}`; a bad value changes nothing, and the settings survive a proxy restart but reset when `lynkeid` exits.

## Reading and editing a whole body

The body in the inspector shows the entire text (pretty-printed when it is JSON, up to 4 MB per body, with a note if a body was longer). **Search & edit…** opens it in a large window:

- **Text** view: the whole body with search (type to highlight every match, Return or the arrows to jump between them, ⌘F also works), **Edit** to change it by hand, **Format** to tidy the JSON.
- **Fields** view (JSON): every field as a row with its path and an editable value, plus a filter box. Edit values one by one; strings stay strings, numbers and `true`/`null` are read as such.
- **Keep as a rewrite rule…** turns your changes into a Rewrite rule: one *Set JSON field* (or *Remove JSON field*) per field you changed, or a single *Replace whole body* if the body is not JSON. You can then review it, switch it on and off, and edit it any time from Rules.

## Rewrite rules (change a call's request or response)

Like Charles' Rewrite, but point-and-click. Right-click any call and choose **Rewrite this call…**. The sheet is filled in with that call's method, host and path. Use **Add change** to pick what to change:

- **Set header** or **Remove header**: pick from the call's own headers (or add a new one) and edit the value.
- **Edit JSON field** or **Remove JSON field**: pick a field from the call's JSON body (shown with its current value), then type the new value (text, a number, `true`, `null`…).
- **Replace text in the body** (plain or regex), **Replace the whole body**, **Change status code** and **Delay the response**.

Changes are grouped under **Request** and **Response** tabs. **Save rule** applies it straight away to live traffic. In **Rules** (toolbar) every rewrite shows what it does, has an on/off switch, and **Edit…** reopens the same sheet to change values or add and remove changes; **New rewrite…** starts one from scratch. Underneath it is the same `rules.yaml` as before, so it also works from the CLI and API.

## Compose and Repeat

**Compose** (toolbar) sends a request you write; **Repeat** and **Edit & Repeat…** in a request's right-click menu resend a captured one, optionally edited. You can send it up to 200 times, one by one or all at once, which is handy for retry and race checks. The requests go through Lynkei, so they show up in the list and your rules and breakpoints apply to them. Only the text of a captured body is copied, so a binary or very large body needs to be pasted in.

## Trust the certificate on this Mac

Like Charles' "Install Charles Root Certificate": press **Install** in the *This Mac* card on the Connect screen, or choose **Help → Install Lynkei Certificate on This Mac…**. It adds Lynkei's certificate to your login keychain as a trusted root (macOS asks for your password). Firefox, Java and Node keep their own certificate lists and need the same `lynkei-ca.pem` added by hand.

## Logs, scenarios, GraphQL, gRPC, analytics, sharing

- **Logs:** with a simulator or Android device running, the inspector gets a *Logs* tab: what the app logged within 2 seconds of the call, with offsets from the request. Streams `simctl spawn … log stream` and `adb logcat`; turn it off in the `…` menu (*Capture device logs*).
- **Memory limit:** in the `…` menu, *Memory limit* (256 MB, 512 MB by default, 1 GB or no limit) caps the request and response bodies kept in memory. Past it, the oldest calls keep their row and headers while their bodies move out of memory; open one and its body is read back from the history on disk. The open call and favourites are never trimmed.
- **Scenarios:** *Rules → Scenarios → Record*, use the app, *Stop & save*. *Replay* answers those calls from the recording with no server (as Mock rules named `scn-<name>-N`). The same files are used by the MCP server.
- **GraphQL:** every operation is its own endpoint (`POST /graphql · GetProducts`), batches are split, and a *GraphQL* tab shows query and variables.
- **gRPC:** calls show as `Service/Method`; messages are decoded without a `.proto` file, as JSON keyed by field number.
- **Analytics:** calls to GA4, Segment, Amplitude, Mixpanel and AppsFlyer get an *Events* tab with the decoded event names and properties.
- **Share a session:** *File → Share Session…* (⇧⌘S) saves the calls in the list, and optionally your rules, scenarios and nearby logs, to one `.lynkei` file; Authorization, Cookie and API-key headers are hidden by default. Double-click a `.lynkei` file (or *File → Open Session…*, ⌘O) to see everything in the list.

## HAR import and export

The **HAR** menu in the Mac app exports the requests matching your current search (or everything stored) as a HAR 1.2 file, and opens HAR files from Lynkei, browsers or Charles. Bodies in an export are the text previews Lynkei keeps, so large or binary bodies are cut or left out.

## Tests and benchmarks

```bash
cd core && cargo test --workspace
```

```bash
cd core && cargo run -p lynkei-bench --release -- --store
```

This measures added latency, request rate and throughput.

CI (`.github/workflows/ci.yml`) runs fmt, clippy, tests, and the Apple build, and runs only when started by hand (private repos use up the free Actions minutes quickly, macOS ones 10 times faster). Run the same checks on your Mac for free with `scripts/check.sh` (`scripts/check.sh core` for just the Rust part).
