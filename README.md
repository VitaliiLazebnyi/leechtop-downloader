# Leechtop Downloader

A CLI utility for downloading files from leechtop.com.

## Installation

To install the gem globally, run:

```bash
gem install leechtop_downloader
```

This will make the `leechtop` command available in your terminal.

## Development

Ruby `>= 3.3` is required; development uses the Ruby in `.ruby-version`.

```bash
bundle install
git config core.hooksPath .githooks   # optional: run the fast gates before every commit
script/check                          # every check CI runs (see below)
```

The project tolerates no warnings and no suppressions. `script/check` runs every check of CI locally: RSpec with
Ruby warnings enabled (any warning fails the run), 100% line and branch coverage and no real network access; the
original spec suite of `main`; RuboCop with every cop enabled; Sorbet at `typed: strict`; YARD (100% documented);
Reek, Flay, Flog and Debride; bundler-audit; mutation testing (every mutation must be killed); and the linters of
the workflows, shell scripts, YAML, Markdown, TOML, spelling, EditorConfig and secrets. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the complete list of gates.

## Usage

The CLI can download files from direct `leechtop.com` links or automatically extract and download multiple links
from any generic HTML webpage. All downloads are saved in the current folder by default, which can be overridden via
the `--destination` option.

### Direct Download

Provide a direct Leechtop URL:

```bash
leechtop download "https://leechtop.com/example1"
```

### Batch Download via HTML Parsing

Provide the URL of an HTML page (like a manga chapter index) containing `leechtop.com` links. The tool will parse the
page, extract all valid links, and download them sequentially:

```bash
leechtop download "https://dl-raw.ac/example-manga-page/"
```

### Multiple URLs

You can pass any combination of direct URLs or generic HTML pages at once:

```bash
leechtop download "https://leechtop.com/example1" "https://dl-raw.ac/example-page/"
```

A URL that fails (a page that does not load, a file that was deleted, a file that cannot be written) is reported, and
the remaining URLs are still downloaded. An argument that is neither an existing file nor an http(s) URL is reported
as well. When at least one URL failed, `leechtop` exits with status 1.

### Batch Download via Text File

You can also pass the path to a local text file (UTF-8) that contains a list of URLs, one per line. The tool will read
the file and download each link:

```bash
# links.txt contains URLs separated by newlines
leechtop download links.txt
```

Empty lines and lines that start with `#` are ignored. A line that is not a valid URL is reported, and the next line
is processed.

### Parallel & Concurrent Downloading

Since `leechtop.com` does not allow parallel downloads, the tool enforces a strict application lock per user account.
If you attempt to run multiple instances of the downloader concurrently in different terminal tabs, any secondary
instances will automatically detect the active process, print an error message, and safely exit to prevent conflicts.
The lock is the file `leechtop_downloader/lock` in your state directory (`$XDG_STATE_HOME`, by default
`~/.local/state`); the operating system releases it when the process ends, however it ends. An account whose home
directory is missing or read-only (some containers and service accounts) cannot create the lock there and ends with
an error: set `XDG_STATE_HOME` to an absolute path of a directory it can write to.

### Options

**`--skip-existing`** (Default: `true`)
By default, the tool skips downloading files that already exist in the destination directory: under the name shown
on the file page (the name files are saved as, with the extension of the name the server sends when the page shows
none), or under the name the server sends, which earlier versions saved files as. A download is written to a partial
file (`<name>.<random>.leechtop-part`) that gets the final name once it is complete, so a file that exists is always
a complete one: a download that is interrupted, or that ends before the server sent as many bytes as it announced,
leaves nothing behind. A partial file that a killed run left behind is removed by a later run once it is a day old.
To download existing files again, pass `--no-skip-existing`; existing files are never overwritten, the new download
is saved with a numeric suffix (`file_1.zip`, `file_2.zip`, ...):

```bash
leechtop download "https://leechtop.com/example1" --no-skip-existing
```

**`--destination`** (Default: `.`)
Specify a custom destination directory for downloaded files:

```bash
leechtop download "https://leechtop.com/example1" --destination="/path/to/custom/dir"
```

**`--max-size`** (Default: `20000`, that is 20 GB)
The largest size of a downloaded file, in megabytes (metric: 1 MB is 1,000,000 bytes); fractions are allowed. A file
that is larger is not downloaded: when the server announces its size (`Content-Length`), it is refused before
anything is read; when the server announces no size, or a wrong one, the download is stopped as soon as more bytes
than the limit were received, and the part that was written is removed. Either way the URL is reported as failed and
the remaining URLs are still downloaded. The default is far above the manga archives the tool is meant for (tens to
hundreds of megabytes per chapter or volume, a few gigabytes for a whole series), and keeps a broken or hostile
server from filling the disk. Pass `0` for no limit:

```bash
leechtop download "https://leechtop.com/example1" --max-size=500   # nothing larger than 500 MB
leechtop download "https://leechtop.com/example1" --max-size=0     # no limit
```

A file is streamed straight into its partial file in the destination directory: it is never held in memory and
never stored in the temporary directory first, so a download only needs free space in the destination. The partial
file is always a new file with a random name: a download never writes to a file that exists, and never through a
symbolic link.

File names come from the network and are always saved inside the destination directory, as visible files: path
separators, control characters and invisible format characters in a name are replaced with `_`, leading dots with one
`_`, and a name longer than 224 bytes is shortened, keeping its extension.
