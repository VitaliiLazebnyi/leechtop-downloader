# Active Defects

None.

## Resolved Defects

- **BUG-LT-001 (Test Cleanup Interference):** Linked to LT-REQ-003. When RSpec tests are executed in the background or
  manually, `file_manager_spec.rb` blindly invokes `FileUtils.rm_rf("downloads")` in its `before` and `after` hooks.
  This deletes the legitimate `downloads` directory created by actual CLI usage if they are executed from the same
  root directory.
- **BUG-LT-002 (Path Traversal in File Names):** Linked to LT-REQ-003. The file name comes from the network (the page
  title, or the `Content-Disposition` header of the download) and was joined to the destination directory unchanged:
  a name such as `../../.bashrc` was written outside the destination, and a page title containing a slash
  (`Vol 1/2.zip`) aborted the run with `Errno::ENOENT`. Path separators and NUL bytes are now replaced with `_`.
- **BUG-LT-003 (One Failing Page Aborted the Batch):** Linked to LT-REQ-002. A page that answered with an HTTP error, or
  a server that could not be reached, raised a `RuntimeError` (or a `Faraday::Error`) that the CLI did not rescue: the
  run stopped with a stack trace and the remaining URLs were never downloaded. Such failures are now reported
  (`Error downloading ...` / `Error fetching links from ...`) and the run continues with the next URL.
- **BUG-LT-004 (Loose leechtop.com URL Check):** Linked to LT-REQ-002. The leechtop.com URL pattern was anchored with
  `^` (start of any line) instead of `\A` (start of the string), so a link whose text contained a newline followed by
  a leechtop.com URL was taken for a leechtop.com link.
- **BUG-LT-005 (Binary Chunk Size):** Linked to LT-REQ-004. Streams were copied in chunks of 8192 bytes, which is
  8 KiB (binary), not 8 kB. The chunk size is now 8000 bytes.
- **BUG-LT-006 (Ruby Warnings from the Executable):** `exe/leechtop` assigned `Encoding.default_external` and
  `Encoding.default_internal` at runtime, which Ruby reports as a warning. The only input it affected, the text file of
  links, is now read as UTF-8 explicitly.
- **BUG-LT-007 (Any Other Error Aborted the Batch):** Linked to LT-REQ-002; reopens BUG-LT-003, whose fix only
  covered the errors of the network layer. Anything else stopped the run with a stack trace and skipped the remaining
  URLs: a line of the links file that is not a URL (a comment, a URL with a space, a mistyped file name), a links file
  with a byte order mark or in a legacy encoding, a file name longer than the file system allows, a destination that
  is a file or cannot be written to. Arguments and lines are now validated (comment lines are ignored, a byte order
  mark is dropped, invalid bytes are replaced), names are shortened, and every error of a URL is reported before the
  next URL is processed.
- **BUG-LT-008 (Truncated File Taken for a Complete One):** Linked to LT-REQ-003. The file was created under its final
  name before its data was copied; an interrupted or failed copy (Ctrl-C, a full disk) left a truncated file that the
  next run skipped as "already exists". The data is now written to a partial file
  (`<name>.<random>.leechtop-part`), which gets the final name once it is complete and is removed otherwise; one
  that a killed run left behind is removed by a later run once it is a day old.
- **BUG-LT-009 (Stale Lock File Blocked a File Forever):** Linked to LT-REQ-007. The per-file `<name>.lock` marker
  survived a killed run, and every later run then skipped the file as "currently being downloaded by another
  process". The marker was redundant with the application lock, which the operating system releases whenever the
  process ends, and was removed.
- **BUG-LT-010 (Two Names for One File):** Linked to LT-REQ-006. Existing files were looked up by the name shown on
  the page, but the file was saved under the name the server sent; when the two differed, every run downloaded the
  file again (`_1`, `_2`, ...). The file is now saved under the name shown on the page; the name the server sent is
  only used when the page shows none.
- **BUG-LT-011 (`.env` of the Current Directory Was Loaded):** The executable loaded the `.env` file of whatever
  directory it was started in, although the tool reads no environment variable of its own: a proxy or certificate
  setting in an unrelated project silently redirected the requests. The `dotenv` dependency was removed.
- **BUG-LT-012 (Application Lock Followed Symbolic Links and Truncated Its Target):** Linked to LT-REQ-007. The lock
  was a fixed name in the shared temporary directory, opened for writing: a symbolic link planted under that name was
  followed and its target truncated, and on a shared temporary directory a second user could not run the tool. The
  lock is now `leechtop_downloader/lock` in the state directory of the user (`$XDG_STATE_HOME`, by default
  `~/.local/state`), is never truncated and is never opened through a symbolic link.
- **BUG-LT-013 (Failures Exited With Status 0):** Linked to LT-REQ-001. A run in which downloads failed ended with
  exit status 0. `leechtop` now exits with status 1 when at least one URL failed.
- **BUG-LT-014 (Redirects Were Not Followed):** Linked to LT-REQ-002. A page that answered with a redirect (for
  example from `http://` to `https://`) failed with `HTTP 301`. Page requests now follow up to five redirects.
- **BUG-LT-015 (Unsafe File Names):** Linked to LT-REQ-003; extends BUG-LT-002. A file name from the network could
  contain control characters (terminal escape sequences, newlines), start with a dot (a hidden file such as
  `.profile` in the destination), be `.` (taken for an existing file) or be longer than the file system allows.
  Control characters, format characters (zero-width spaces, the right-to-left override) and bytes that are not
  UTF-8 are replaced with `_`, leading dots with one `_`, Unicode blanks around the name are removed, and names are
  shortened to 224 bytes, keeping the extension.
- **BUG-LT-016 (Links Missed or Downloaded Twice):** Linked to LT-REQ-002. Links were only recognized when written as
  an absolute, lower-case `http(s)://leechtop.com/` URL, and a link that a page repeats was processed once per
  occurrence. Links are now resolved against the URL of the page, compared without regard to letter case, and
  processed once.
- **BUG-LT-017 (Temporary Files Not Released):** Linked to LT-REQ-003. The temporary file of a download stayed open
  and on disk until the garbage collector or the end of the run removed it. It is now closed and deleted as soon as
  the file is saved, or the download fails.
- **BUG-LT-018 (Download Buffered in the Temporary Directory, Without a Size Limit):** Linked to LT-REQ-003 and
  LT-REQ-009; completes BUG-LT-017. A file was first downloaded into the system's temporary directory and then copied
  to the destination, so a run needed free space for the file in both places, and nothing limited the size a server
  may send: a broken or hostile direct link could fill the disk. A file is now streamed straight into
  its partial file in the destination, in chunks, without a temporary file, and a file larger than the size
  limit (`--max-size`, 20 GB by default, `0` for none) is refused: from the size the server announces before anything
  is read, else as soon as more bytes than the limit were received. The partial file is removed and the next URL is
  processed.
- **BUG-LT-019 (Shared Partial File Was Reused, Followed and Replaced):** Linked to LT-REQ-003 and LT-REQ-006; found
  in review before BUG-LT-008 was released. The partial file had the fixed name `<name>.leechtop-part` and was opened
  for writing whatever was there: two runs into one destination that the application lock does not cover (two
  accounts, two machines on a network share) wrote into the same file and one of them published the mixture as a
  complete download; a symbolic link under that name was written through; a finished download with that name was
  destroyed; and the rename to the final name replaced a file that appeared after the name was chosen. Every download
  now has a partial file of its own (`<name>.<8 random hexadecimal digits>.leechtop-part`) that is created
  exclusively, which also refuses a symbolic link, and only the file a download created is removed afterwards. The
  final name is given with a hard link, which fails instead of replacing a file (the next free name is then taken; a
  file system without hard links falls back to a rename). No file is saved under a name that ends in
  `.leechtop-part`.
- **BUG-LT-020 (Download Cut Short by the Server Saved as Complete):** Linked to LT-REQ-003; extends BUG-LT-008.
  Net::HTTP reports a connection that the server or a proxy closes before `Content-Length` bytes were sent as the
  regular end of the body, so the truncated file got its final name, the run ended with status 0 and later runs
  skipped the file. The bytes received are now compared with the announced size: a download that differs fails that
  URL and its partial file is removed. A response without an announced size (chunked or compressed) cannot be
  checked this way; a chunked body that is cut short is an error of the connection already.
