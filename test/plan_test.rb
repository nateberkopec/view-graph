# frozen_string_literal: true

require_relative "test_helper"

class PlanTest < Minitest::Test
  LateStart = ViewGraph::RenderGuard::LateStart

  def test_start_runs_independent_fetches_together_without_a_reader
    plan = Class.new(ViewGraph) do
      fetch(:left, connection: false) do |gate:, **|
        gate.count_down
        gate.wait(5)
      end
      fetch(:right, connection: false) do |gate:, **|
        gate.count_down
        gate.wait(5)
      end
    end
    gate = Concurrent::CountDownLatch.new(2)
    page = plan.start(gate:)

    assert gate.wait(5), "both fetches must be running before either finishes or is read"
    assert page.left
    assert page.right
  end

  def test_dependent_receives_parents_in_declared_order_then_the_start_keywords
    plan = Class.new(ViewGraph) do
      input :title
      fetch(:one, connection: false) { 1 }
      fetch(:two, connection: false) { 2 }
      fetch(:both, after: %i[two one], connection: false) { |two, one, title:, **rest| [two, one, title, rest] }
    end
    page = plan.start(title: "Catalog", extra: :kept)

    assert_equal [2, 1, "Catalog", { extra: :kept }], page.both
    assert_equal "Catalog", page.title
  end

  def test_only_declared_names_become_readers
    plan = Class.new(ViewGraph) do
      input :title
      fetch(:names, connection: false) { [] }
    end
    page = plan.start(title: "Catalog", scope: :undeclared)

    assert_respond_to page, :title
    assert_respond_to page, :names
    refute_respond_to page, :scope
  end

  def test_the_started_page_is_frozen_but_loader_results_are_not
    plan = Class.new(ViewGraph) { fetch(:name, connection: false) { String.new("anvil") } }
    page = plan.start

    assert_predicate page, :frozen?
    refute_predicate page.name, :frozen?
    assert_raises(FrozenError) { page.fetch(:more) { flunk } }
  end

  def test_computed_input_runs_once_on_the_calling_thread_before_any_fetch
    calls = Concurrent::Array.new
    plan = Class.new(ViewGraph) do
      input(:allowed?) do |policy:, **|
        calls << [:input, Thread.current]
        policy
      end
      fetch(:details, after: :allowed?, connection: false) do |allowed, policy:, **|
        calls << [:fetch, Thread.current]
        [allowed, policy]
      end
    end
    page = plan.start(policy: true)

    assert_equal [true, true], page.details
    assert page.allowed?
    assert page.allowed?
    assert_equal [:input, Thread.current], calls.first
    assert_equal 1, calls.count { |kind, _| kind == :input }
    refute_same Thread.current, calls.last.last
  end

  def test_reading_waits_for_the_existing_result_and_never_retries
    attempts = Concurrent::AtomicFixnum.new
    plan = Class.new(ViewGraph) do
      fetch(:bad, connection: false) do
        attempts.increment
        raise ArgumentError, "failed lookup"
      end
      fetch(:dependent, after: :bad, connection: false) { flunk }
    end
    page = plan.start

    %i[dependent bad bad].each do |field|
      error = assert_raises(ArgumentError) { page.public_send(field) }
      assert_equal "failed lookup", error.message
    end
    assert_equal 1, attempts.value
  end

  def test_invalid_declarations_are_rejected_when_the_class_is_defined
    assert_raises(ArgumentError) { Class.new(ViewGraph) { fetch(:missing_loader) } }
    assert_raises(ArgumentError) { Class.new(ViewGraph) { input(:one, :two) { 1 } } }
    assert_raises(KeyError) { Class.new(ViewGraph) { fetch(:orphan, after: :unknown) { 1 } } }
    assert_raises(ArgumentError) do
      Class.new(ViewGraph) do
        input :title
        fetch(:title) { 1 }
      end
    end
    assert_raises(NoMethodError) { Class.new(ViewGraph).fetch(:outside) { 1 } }
  end

  def test_starting_during_guarded_rendering_raises_before_inputs_or_fetches_run
    ran = Concurrent::AtomicBoolean.new
    plan = Class.new(ViewGraph) do
      input(:prepared) { ran.make_true }
      fetch(:loaded, connection: false) { ran.make_true }
    end

    assert_raises(LateStart) { ViewGraph::RenderGuard.check("catalog/index") { plan.start } }
    assert_raises(LateStart) { ViewGraph::RenderGuard.check("catalog/index") { plan.new } }
    assert_raises(LateStart) { ViewGraph::RenderGuard.check("catalog/index") { ViewGraph.start } }
    refute_predicate ran, :true?
  end
end
