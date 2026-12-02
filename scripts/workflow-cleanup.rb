#!/usr/bin/ruby
# Internal helper, called only after integration-cleanup.sh verifies mount absence.
# Validate the entire known test repository before removing any entry. No rm -rf.
require 'find'
repo = ARGV.fetch(0)
exit 0 unless File.exist?(repo) || File.symlink?(repo)
raise 'Unexpected repository name' unless File.basename(repo) == 'workflow-repo'
device = File.lstat(File.dirname(repo)).dev
files = %w[tracked.txt .git/HEAD .git/config .git/description .git/index .git/COMMIT_EDITMSG
           .git/refs/heads/main .git/refs/heads/feature .git/logs/HEAD
           .git/logs/refs/heads/main .git/logs/refs/heads/feature]
directories = %w[. .git .git/objects .git/objects/info .git/objects/pack .git/refs
                 .git/refs/heads .git/refs/tags .git/logs .git/logs/refs .git/logs/refs/heads]
entries = []
Find.find(repo) do |path|
  relative = path == repo ? '.' : path.delete_prefix(repo + '/')
  info = File.lstat(path)
  raise "Unexpected workflow entry retained: #{relative}" if info.symlink? || info.dev != device
  allowed = if info.directory?
    directories.include?(relative) || relative.match?(%r{\A\.git/objects/[0-9a-f]{2}\z})
  elsif info.file?
    files.include?(relative) || relative.match?(%r{\A\.git/objects/[0-9a-f]{2}/(?:[0-9a-f]{38}|tmp_obj_[A-Za-z0-9]{6})\z})
  else
    false
  end
  raise "Unknown workflow entry retained: #{relative}" unless allowed
  entries << [path, info.directory?]
end
entries.reverse_each { |path, directory| directory ? Dir.rmdir(path) : File.unlink(path) }
