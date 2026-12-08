# frozen_string_literal: true

require_relative "test_helper"
require "open3"

class ExecutorsTest < Minitest::Test
  FakePool = Struct.new(:max_connections)

  def pool = ActiveRecord::Base.connection_pool

  def test_each_pool_has_one_shared_executor_as_wide_as_the_pool
    skip "VIEW_GRAPH_CONNECTIONS overrides the width" if ENV.key?("VIEW_GRAPH_CONNECTIONS")

    assert_same ViewGraph::Executors.for(pool), ViewGraph::Executors.for(pool)
    assert_equal pool.max_connections, ViewGraph::Executors.for(pool).max_length
    assert_equal 3, ViewGraph::Executors.for(FakePool.new(3)).max_length
    assert_equal :immediate, ViewGraph::Executors.for(FakePool.new(1))
    assert_raises(ArgumentError) { ViewGraph::Executors.for(FakePool.new(nil)) }
  end

  def test_view_graph_connections_lowers_the_width_and_must_be_positive
    script = 'require "view_graph"; pool = Struct.new(:max_connections); ' \
             "print [5, nil].map { |max| ViewGraph::Executors.for(pool.new(max)).max_length }.inspect"
    widths = lambda do |requested|
      Open3.capture2e({ "VIEW_GRAPH_CONNECTIONS" => requested }, RbConfig.ruby, "-Ilib", "-e", script, chdir: File.expand_path("..", __dir__))
    end

    assert_equal "[2, 2]", widths.call("2").first
    output, status = widths.call("0")
    refute_predicate status, :success?
    assert_includes output, "VIEW_GRAPH_CONNECTIONS must be positive"
  end

  def test_workers_keep_the_role_and_shard_and_cannot_write
    plan = Class.new(ViewGraph) do
      fetch(:context) { [Thread.current, ActiveRecord::Base.current_role, ActiveRecord::Base.current_shard] }
      fetch(:write) { Widget.create!(name: "from a worker") }
    end
    page = plan.start

    thread, *context = page.context
    refute_same Thread.current, thread
    assert_equal [ActiveRecord::Base.current_role, ActiveRecord::Base.current_shard], context
    assert_raises(ActiveRecord::ReadOnlyError) { page.write }
  end

  def test_only_fetches_that_ask_for_a_connection_hold_one
    plan = Class.new(ViewGraph) do
      fetch(:leased) { ActiveRecord::Base.connection_pool.active_connection? }
      fetch(:unleased, connection: false) { ActiveRecord::Base.connection_pool.active_connection? }
    end
    page = plan.start

    assert page.leased
    refute page.unleased
  end

  def test_a_held_connection_or_open_transaction_runs_the_plan_inline
    plan = Class.new(ViewGraph) { fetch(:thread) { Thread.current } }

    refute_same Thread.current, plan.start.thread
    pool.with_connection { assert_same Thread.current, plan.start.thread }
    ActiveRecord::Base.transaction { assert_same Thread.current, plan.start.thread }
  end
end
