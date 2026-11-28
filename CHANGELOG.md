# Changelog

## Unreleased

### Security

- A downloaded file may not be larger than a size limit, 20 GB by default, so that a broken or hostile server cannot
  fill the disk. The new `--max-size` option sets the limit in megabytes (`--max-size=0`: no limit). A larger file is
  refused from the size the server announces (`Content-Length`) before anything is read, or, when the server announces
  no size or a wrong one, as soon as more bytes than the limit were received; the partial file is removed, the URL is
  reported as failed and the next URL is processed (BUG-LT-018).
- File names can no longer contain control characters (terminal escape sequences, newlines), start with a dot or
  exceed the length the file system allows: such characters are replaced with `_`, and names are shortened to
  240 bytes, keeping the extension (BUG-LT-015).
- The application lock moved from the shared temporary directory to `leechtop_downloader/lock` in the state
  directory of the user (`$XDG_STATE_HOME`, by default `~/.local/state`); it is never truncated and never opened
  through a symbolic link (BUG-LT-012).
- The `.env` file of the current directory is no longer loaded; the `dotenv` dependency was removed (BUG-LT-011).

### Fixed

- No error of one URL aborts the run anymore: invalid lines of a links file (now also read with a byte order mark or
  in a legacy encoding), names that are too long and file system errors are reported, and the next URL is processed
  (BUG-LT-007).
- A download is written to `<name>.leechtop-part` and renamed once it is complete, so an interrupted run never
  leaves a truncated file that later runs skip as existing (BUG-LT-008).
- A lock file left behind by a killed run no longer makes later runs skip the file forever (BUG-LT-009).
- A file whose page and server names differ is no longer downloaded again on every run (BUG-LT-010).
- Page requests follow up to five redirects (BUG-LT-014).
- Relative, protocol-relative and mixed-case leechtop.com links are recognized, and a link that a page repeats is
  downloaded once (BUG-LT-016).
- A file is streamed straight into `<name>.leechtop-part` in the destination directory, in chunks: it is no longer
  downloaded into the temporary directory first and copied from there, so a download needs free space in the
  destination only, and no temporary file is left behind (BUG-LT-017, BUG-LT-018).
- File names from the page title or the `Content-Disposition` header can no longer write outside the destination
  directory; path separators and NUL bytes are replaced with `_` (BUG-LT-002).
- A page that fails to load, or a server that cannot be reached, no longer aborts the whole run: the error is printed
  and the next URL is processed (BUG-LT-003).
- Only strings that start with a leechtop.com URL are treated as leechtop.com links (BUG-LT-004).
- Streams are copied in metric 8 kB chunks (BUG-LT-005).
- The executable no longer triggers Ruby warnings; the text file of links is read as UTF-8 (BUG-LT-006).
- The release workflow publishes the version committed in `lib/leechtop_downloader/version.rb` and refuses a tag
  that does not match it, instead of rewriting the version from the tag at release time.

### Changed

- `leechtop` exits with status 1 when at least one URL could not be downloaded (BUG-LT-013); the messages are still
  printed to standard output.
- Files are saved under the name shown on the page; the name the server sends (`Content-Disposition`) is only used
  when the page shows none (BUG-LT-010).
- `LeechtopDownloader::Client.download` and `.download_from_html` return the opened download (a
  `Down::ChunkedIO`, which reads the file from the network as it is read and must be closed by the caller) instead
  of a temporary file that already holds it; a connection that fails while the file is read is reported like one
  that fails before (BUG-LT-018).
- Lines of a links file that start with `#` are ignored; an argument that is neither an existing file nor an
  http(s) URL is reported instead of being requested.
- Only one instance runs at a time per user account, no longer per temporary directory (BUG-LT-012).
- The release workflow only releases commits of `main`, publishes to RubyGems before it creates the GitHub release,
  and no longer installs the development bundle in the job that publishes.
- Ruby 3.3 or newer is required (Ruby 3.2 reached its end of life); development uses Ruby 4.0.9.
- Runtime dependencies require their current releases: down 5.6, faraday 2.15, nokogiri 1.19 and thor 1.5.
- Pull requests fail on any added dependency whose OpenSSF Scorecard is below 3, except for the per-package
  allowances (with their reasons) in `.github/dependency-review.yml`.
- `Gemfile.lock` is committed, so CI checks the exact bundle the Sorbet RBIs were generated from.
- The locked bundle, RubyGems and Bundler (4.0.24), the GitHub Actions and the CI tools are at their newest releases
  (2026-11-07), including the rubocop-md 3.0 development dependency.
- Failures to find the download button, its tokens, the nonce or the direct link raise
  `LeechtopDownloader::Client::ExtractionError` (a `LeechtopDownloader::Error`) instead of a bare `RuntimeError`;
  `Client.download` still reports them as a `DownloadError` with the same message.
- Every check runs at its strictest setting: every RuboCop cop, Flog and Debride, every Ruby command with `-w`,
  and linters for every other file type (ShellCheck with every optional check, shfmt, yamllint, markdownlint,
  Taplo, typos, editorconfig-checker, actionlint, zizmor's pedantic persona and gitleaks), at pinned versions
  (`tools/`). `script/check` runs every check of CI locally. Every CI job runs behind Harden-Runner, with the
  network limited to the endpoints it needs.
- The internals of the CLI moved into `LeechtopDownloader::Downloader`, `AppLock` and `Filename`;
  `LeechtopDownloader::CLIHelpers` was removed.

### Removed

- The per-file `<name>.lock` marker next to a download (BUG-LT-009); the application lock already keeps two
  instances from downloading at once.
