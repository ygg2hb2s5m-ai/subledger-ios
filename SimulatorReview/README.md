# Orbidue v53 Apple Silicon review

The branch-only workflow verifies public demo assets and the assembled web files against the original v53 archive, then disables feedback. It builds the unmodified Duo controller for arm64 and adds a test bridge to a separate standard-scheme build.

A single iPhone Simulator session exercises both layouts via their visible controls, checks the synthetic entry after the round trip, and requests a landscape rotation. Captures come from WKWebView on the simulator and exclude system chrome. The last view includes the test entry. No user data, application bundle or complete artwork library is uploaded as an artifact.
