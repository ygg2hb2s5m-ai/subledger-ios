# Orbidue v53 simulator review

The branch-only workflow assembles a temporary build using the public demo assets pinned in the manifest. It verifies the v53 Web directory against the project archive before disabling online feedback. The app and full artwork are not uploaded as artifacts.

The first build launches four layouts and requests a landscape rotation for the expanded layout. The Debug-only capture hook reads WKWebView images from the actual iOS Simulator without the system status bar. A separate test build drives the app controls inside WKWebView, saves one synthetic entry, switches between layouts and checks persistence. Screenshots are captured before test data is added.
