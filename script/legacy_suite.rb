#!/usr/bin/env ruby
# typed: true
# frozen_string_literal: true

# Copyright (c) 2026 Vitalii Lazebnyi

# Runs the ORIGINAL spec files of this gem (as they were on `main` before the hardening pass) against the
# current `lib/`, to prove that the public behavior did not change. Every example of the original suite must
# pass; there is no list of tolerated failures. The only edits made to the original files are listed below,
# each with its reason; the expectations themselves are unchanged. The one feature that was removed on purpose
# (the per-file lock, edit 5) has its examples left out, by name and by count.

require 'fileutils'
require 'json'
require 'open3'

# The last commit of `main` before the pass; its spec directory is the original suite.
ORIGINAL_COMMIT = '33edfa900a273c72cd9423c433203c9fe70bc91f'
# How many examples that suite has; fewer would mean part of it silently stopped running.
ORIGINAL_EXAMPLES = 43
# How many of them specify the per-file lock that was removed (edit 5).
REMOVED_EXAMPLES = 4
# The tag that leaves those examples out of the run.
REMOVED_TAG = 'removed_download_lock'

root = File.expand_path('..', __dir__)
work = File.join(root, 'tmp', 'legacy')
FileUtils.rm_rf(work)
FileUtils.mkdir_p(work)

archive, status = Open3.capture2('git', 'archive', ORIGINAL_COMMIT, 'spec', chdir: root, binmode: true)
abort "git archive #{ORIGINAL_COMMIT} failed (is the full history fetched?)" unless status.success?
_, status = Open3.capture2('tar', '-x', '-C', work, stdin_data: archive, binmode: true)
abort 'tar failed' unless status.success?
# The original spec_helper loads the code with `require_relative '../lib/leechtop_downloader'`. A link (not a
# copy) lets Ruby recognize the files Bundler already loaded from the gemspec (version.rb), which a copy would
# load a second time, redefining their constants.
File.symlink(File.join(root, 'lib'), File.join(work, 'lib'))

# Edits the files of the original suite.
module LegacySuite
  # Applies +edits+ (pairs of original text and replacement) to a file of the original suite; every original
  # text must still be present, so that an edit can never silently stop applying.
  # @param path [String]
  # @param edits [Array<Array(String, String)>]
  # @return [void]
  def self.adapt(path, edits)
    text = File.read(path)
    edits.each do |before, after|
      abort("#{path} no longer contains:\n#{before}") unless text.include?(before)

      text = text.gsub(before, after)
    end
    File.write(path, text)
  end
end

# 1. SimpleCov: the original spec_helper calls `add_filter`, which the current SimpleCov renamed to `skip`
#    (the old name prints a DEPRECATION notice on every run), and enforces a 100% coverage floor on the
#    files the original suite loads. Coverage is enforced by this release's own suite, so here the floor is
#    dropped and only the rename is applied.
LegacySuite.adapt(
  File.join(work, 'spec', 'spec_helper.rb'),
  [
    %w[add_filter skip],
    ['minimum_coverage line: 100, branch: 100', 'minimum_coverage line: 0, branch: 0']
  ]
)

cli_spec = File.join(work, 'spec', 'leechtop_downloader', 'cli_spec.rb')
LegacySuite.adapt(
  cli_spec,
  [
    # 2. The mojibake repair moved from the CLI instance (where it was a public method only because a
    #    helper module was mixed in) to LeechtopDownloader::Filename; the inputs and expected outputs of
    #    its four examples are unchanged.
    ['cli.fix_encoding(', 'LeechtopDownloader::Filename.repair_encoding('],
    # 3. The links-file example stubs two internals that changed: the private CLI#process_url (the CLI
    #    now hands every URL to a Downloader built from its options) and File.readlines(path,
    #    chomp: true) (the file is now read line by line with File.foreach, as UTF-8 explicitly, replacing
    #    the global Encoding settings of the executable, which Ruby warns about). The example still checks
    #    that exactly the two non-empty lines are processed, with the default options (which now include the
    #    default size limit of 20 GB, see edit 7).
    [
      'allow(File).to receive(:readlines).with(file_path, chomp: true)',
      'allow(File).to receive(:foreach).with(file_path, chomp: true, encoding: Encoding::UTF_8)'
    ],
    ['allow(cli).to receive(:process_url)', <<~RUBY.strip],
      downloader = LeechtopDownloader::Downloader.new(skip_existing: true, destination: '.')
              allow(LeechtopDownloader::Downloader).to receive(:new)
                .with(skip_existing: true, destination: '.', max_size: 20_000_000_000).and_return(downloader)
              allow(downloader).to receive(:process)
    RUBY
    [
      "expect(cli).to have_received(:process_url).with(first_url, skip_existing: true, destination: '.')",
      'expect(downloader).to have_received(:process).with(first_url)'
    ],
    [
      "expect(cli).to have_received(:process_url).with(second_url, skip_existing: true, destination: '.')",
      'expect(downloader).to have_received(:process).with(second_url)'
    ],
    [
      'expect(cli).to have_received(:process_url).exactly(2).times',
      'expect(downloader).to have_received(:process).exactly(2).times'
    ]
  ]
)

# 5. The per-file lock (`<name>.lock` next to the download) was removed: a lock file left behind by a killed run
#    made every later run skip that file forever, and the application lock (LT-REQ-007) already keeps two
#    instances from downloading at once. The four examples of the context that specifies that lock file (its
#    creation, its removal, and the "currently being downloaded by another process" message) are left out.
LegacySuite.adapt(
  cli_spec,
  [["'when concurrent downloading occurs' do", "'when concurrent downloading occurs', :#{REMOVED_TAG} do"]]
)

# 7. The file is no longer downloaded into a temporary file by Down.download and copied from there: it is
#    opened with Down.open and streamed straight into the destination (BUG-LT-018), without the cache that
#    would let the stream be rewound (`rewindable: false`; that cache is a temporary file again). The examples
#    that stub the Down call stub the new one; what they expect of Client.download and
#    Client.download_from_html (the stream that Down returns, and the DownloadError messages) is unchanged.
LegacySuite.adapt(
  File.join(work, 'spec', 'leechtop_downloader', 'client_spec.rb'),
  [
    ['allow(Down).to receive(:download)', 'allow(Down).to receive(:open)'],
    ['read_timeout: 60)', 'read_timeout: 60, rewindable: false)']
  ]
)

# 4. Like this release's spec_helper, every Sorbet signature is evaluated once the code is loaded: an example
#    that stubs a method whose signature was never evaluated makes sorbet-runtime drop it with a warning.
File.write(File.join(work, 'spec', 'evaluate_signatures.rb'), "T::Utils.run_all_sig_blocks\n")

result = File.join(work, 'result.json')
rspec = %W[bundle exec rspec --options #{File::NULL} -I spec -r spec_helper -r evaluate_signatures]
rspec.push('--tag', "~#{REMOVED_TAG}", '--format', 'json', '--out', result)
rspec.concat(Dir.glob('spec/**/*_spec.rb', base: work))
# 6. The application lock moved from the temporary directory (which the original spec_helper redirects through
#    TMPDIR) to the state directory of the user; XDG_STATE_HOME keeps it inside the work directory, so that the
#    suite neither touches the home directory nor is locked out by a running downloader.
# The per-example JSON result is judged, not the exit code.
system(
  { 'BUNDLE_GEMFILE' => File.join(root, 'Gemfile'), 'XDG_STATE_HOME' => File.join(work, 'state') },
  *rspec,
  chdir: work,
  out: File::NULL
)

report = JSON.parse(File.read(result))
failed =
  report.fetch('examples').filter_map do |example|
    next unless example.fetch('status') == 'failed'

    "#{example.fetch('full_description')}: #{example.dig('exception', 'message')}"
  end
count = report.dig('summary', 'example_count')
puts "Original suite: #{count} examples (#{REMOVED_EXAMPLES} left out), #{failed.size} failing"
failed.each { |name| warn "FAILURE: #{name}" }
errors = report.dig('summary', 'errors_outside_of_examples_count') || 0
warn "#{errors} error(s) outside of examples (the suite did not load)" if errors.positive?
exit(failed.empty? && errors.zero? && count == ORIGINAL_EXAMPLES - REMOVED_EXAMPLES ? 0 : 1)
