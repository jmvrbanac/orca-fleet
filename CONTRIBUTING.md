# Contributing

Issues and pull requests are welcome.

- Run `scripts/check-all.sh` before opening a PR. It is offline and needs no tailnet, root or running fleet. CI runs it too.
- Keep secrets, real tailnet names, hostnames and personal logins out of commits, including examples and docs.
- Changes to the isolation model (ACL policy, networks, secrets layout, prod gate) should update the matching docs and checks in the same PR.
- Small fixes and docs go straight to a PR. For larger or security-relevant changes, open an issue first to discuss.
- By contributing you agree your contribution is licensed under the Apache License 2.0 (see [LICENSE](LICENSE)).

Be kind and constructive in issues and reviews.
