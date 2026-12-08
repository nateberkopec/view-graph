# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
ENV.fetch("DATABASE_URL") { abort "Set DATABASE_URL to a disposable PostgreSQL database" }

require "minitest/autorun"
require "tmpdir"
require "view_graph"
require "action_controller/railtie"
require "active_record/railtie"
require "rack/mock"

class TestApplication < Rails::Application
  config.root = Dir.mktmpdir("view-graph-test")
  at_exit { FileUtils.remove_entry(config.root) }
  config.eager_load = false
  config.secret_key_base = "0" * 64
  config.hosts.clear
  config.action_dispatch.show_exceptions = :none
  config.logger = Logger.new(IO::NULL)
end

TestApplication.initialize!
ActiveRecord::Migration.verbose = false
ActiveRecord::Schema.define do
  create_table(:widgets, force: true) { |t| t.string :name }
end

class Widget < ActiveRecord::Base; end
Widget.create!(name: "anvil")

if ViewGraph::Executors.for(ActiveRecord::Base.connection_pool) == :immediate
  abort "The tests need a database pool with at least two connections"
end

class Minitest::Test
  # Rails wraps an error raised inside a template in ActionView::Template::Error.
  def assert_guard_raises(expected, &block)
    error = assert_raises(expected, ActionView::Template::Error, &block)
    error = error.cause if error.is_a?(ActionView::Template::Error)
    assert_kind_of expected, error
    error
  end
end

# Loading the schema leases a connection to this thread, which would make every plan run inline.
ActiveRecord::Base.connection_pool.release_connection
