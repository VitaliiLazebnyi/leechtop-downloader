# Security policy

## Supported versions

Security fixes are applied to the latest released version of `leechtop_downloader`.

## Reporting a vulnerability

Please report suspected vulnerabilities privately rather than opening a public issue.

- Preferred: GitHub's **Report a vulnerability** flow under the repository's
  [Security tab](https://github.com/VitaliiLazebnyi/leechtop-downloader/security) (private vulnerability reporting).
- Alternatively, email <vitalii.lazebnyi.github@gmail.com> with the details.

Include a description of the issue, the affected version and a minimal reproduction if possible. You can expect an
acknowledgement within a few business days. Once a fix is prepared, a patched release is published to RubyGems and
the advisory is disclosed.

## Scope

`leechtop_downloader` is a command-line tool: it fetches the pages and the files of the `leechtop.com` links it is
given, or of the links it finds on a page it is given, and writes the files to the destination folder. Treat every
downloaded file as untrusted content. It reads no configuration from the environment or from the current directory
(no `.env` file); like any Ruby HTTP client, it honors the proxy and certificate variables of the process
environment (`HTTPS_PROXY`, `SSL_CERT_FILE`, ...).

## Supply-chain safeguards

Releases are built by the tag-triggered workflow, from the `release` environment. The workflow only releases a
commit of `main`, and only after that commit passes the gates of `rake` again (the specs with full coverage, the
original suite, RuboCop, Sorbet, YARD, Reek, Flay, Flog, Debride and bundler-audit); the other gates (mutation
testing, the linters and scanners of `script/lint.sh`, CodeQL and the supported-Ruby matrix) run on every push to
`main` and on every pull request, not again at release time. Releases are signed with the certificate in `certs/`
and published to RubyGems through OIDC trusted publishing before the GitHub release is created.
CI runs bundler-audit, dependency review, gitleaks, CodeQL, zizmor and the OpenSSF Scorecard; every job runs behind
a network egress allow list (`step-security/harden-runner`). Every GitHub Action is pinned to a full commit SHA, every
downloaded tool to its SHA-256, and Dependabot proposes updates after a one-week cooldown.
