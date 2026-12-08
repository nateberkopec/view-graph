# frozen_string_literal: true

require "rake/testtask"

Rake::TestTask.new do |t|
  t.libs = %w[lib test]
  t.pattern = "test/**/*_test.rb"
  t.warning = false
end

desc "Build the gem, failing on any gemspec warning"
task(:build) { sh "gem build --strict view_graph.gemspec" }

task default: %i[test build]
