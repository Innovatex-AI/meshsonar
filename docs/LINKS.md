# Links

Where every MeshSonar link opens. The website keeps the same page (`docs/links.md` in the site repo); change both together.

## The rules

1. Tapped inside the app: opens in the app. A link with `web=1` is meant for the website and opens in the browser page.
2. Tapped in a browser: stays in the browser.
3. Clicked in another program on a computer: opens in the browser.
4. Tapped in a message, a mail or another app on a phone: opens in the app when it is installed, else on the website.
5. A link opens the thing it names (that node, packet, observer, channel), never the list it sits in.
6. A link to something we cannot find shows "Looking for this?" with the likely matches. No link ends in a bare 404.
7. A link that ever worked keeps working.

## Link forms

| Link | Opens | Read by |
|---|---|---|
| `/nodes/<64 hex>`, `/repeaters/<64 hex>`, `/nodes?sel=<64 hex>`, `/map?panel=repeater:<64 hex>` | that node | `NetworkRequest.parse` |
| `/packets/<hash>`, `/packets?hash=` | that packet | same |
| `/observers/<id>` | that observer | same |
| `/channels?ch=`, `/channels/<id>` | that channel | same |
| `/map?panel=live&packet=` | the live map on that packet | same |
| a list with its own search or filter (`q`, `role`, `status`, `heard`) | the website, which has those filters | the in-app browser page |
| `/share/plan` | Plan | plan inbox |
| any other meshsonar.com page | the website, in the in-app browser page | `AppState.offerLink` |
| `meshcore://contact/add`, `meshcore://channel/add` | asks, then adds it (MeshCore's own form, also in our QR codes) | mesh links |

A link may sit on `meshsonar.com` or a region's own address, with or without `?region=`. With no region the app looks the thing up in
every region (`lib/ui/network/open_target.dart`).

## How each system behaves

- **iPhone, iPad**: iOS hands our links to the app from any program. Safari keeps taps within one address in Safari. On another website
  iOS may open the app; it does not tell the app which browser the link came from. A long press offers the choice, and the back link at
  the top left returns to the browser.
- **Mac**: macOS treats the iPad app like the phone app and hands it every link clicked outside a browser. There is no setting to refuse,
  so the app passes the link to the default browser (`lib/core/link_gate.dart`). The app comes forward for a moment first.
- **Android**: a link from a known browser goes back to that browser, before the app starts drawing (`MainActivity.kt`, `backToBrowser`).
  `openExternalUrl` names the browser for our own addresses, because a plain VIEW would come back to the app.
- Both hand-backs keep the link when the same one returns within ten seconds, so a link never goes round in a circle.

Tests: `test/core/network_request_test.dart`, `test/core/link_gate_test.dart`, `test/ui/network_tab/network_tab_test.dart`.
