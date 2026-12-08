# frozen_string_literal: true

require_relative "test_helper"

class RenderingTest < Minitest::Test
  UndeclaredQuery = ViewGraph::RenderGuard::UndeclaredQuery

  class TitlePage < ViewGraph
    input :title
    fetch(:names) { Widget.order(:name).pluck(:name) }
  end

  class RelationPage < ViewGraph
    fetch(:widgets) { Widget.order(:name) }
  end

  class NestedRelationPage < ViewGraph
    fetch(:widgets) { { rows: Widget.order(:name) } }
  end

  class Card
    def initialize(page:) = @page = page

    def render_in(_view_context) = "card:#{@page.title}"

    def format = :html
  end

  class PagesController < ActionController::Base
    include ViewGraph::Rendering

    prepend_view_path File.expand_path("views", __dir__)

    def show = render_page(TitlePage.start(title: "Catalog"))

    def other = render_page(TitlePage.start(title: "Other"), template: "show")

    def card = render_page(TitlePage.start(title: "Catalog"), view: Card)

    def static = render_page

    def static_query = render_page(template: "query")

    def query = render_page(TitlePage.start(title: "Catalog"))

    def cached
      ActiveRecord::Base.cache do
        Widget.order(:name).to_a
        render_page(template: "query")
      end
    end

    def relation = render_page(RelationPage.start, template: "widgets")

    def nested_relation = render_page(NestedRelationPage.start)

    def implicit_query; end

    def eager_argument = render(json: Widget.order(:name).to_a)

    def lazy_argument = render(json: Widget.order(:name), status: :internal_server_error)

    def block = render_page(TitlePage.start(title: "Catalog")) { |page| render json: page.names }

    def block_query = render_page { render json: Widget.order(:name).to_a }

    def block_io = render_page { render plain: File.basename(File.read(__FILE__).lines.first.strip) }
  end

  def get(action) = Rack::MockRequest.new(PagesController.action(action)).get("/")

  def test_render_page_passes_the_page_to_the_action_template_a_named_template_or_a_view
    assert_equal "Catalog:anvil", get(:show).body.strip
    assert_equal "Other:anvil", get(:other).body.strip
    assert_equal "card:Catalog", get(:card).body.strip
  end

  def test_render_page_without_a_plan_renders_a_guarded_empty_page_without_an_executor
    original = ViewGraph::Executors.method(:for)
    ViewGraph::Executors.define_singleton_method(:for) { |*| raise "a static page must not set up an executor" }

    assert_equal "static:false", get(:static).body.strip
    assert_guard_raises(UndeclaredQuery) { get(:static_query) }
  ensure
    ViewGraph::Executors.define_singleton_method(:for, original)
  end

  def test_a_query_during_render_page_names_the_template_and_the_sql
    error = assert_guard_raises(UndeclaredQuery) { get(:query) }

    assert_includes error.message, "rendering_test/pages/query issued Widget Load during render"
    assert_includes error.message, "SELECT"
  end

  def test_a_query_cache_hit_during_rendering_is_still_a_query
    error = assert_guard_raises(UndeclaredQuery) { get(:cached) }

    assert_includes error.message, "issued CACHE Widget Load"
  end

  def test_a_relation_returned_by_a_fetch_is_loaded_by_the_worker
    assert_equal "anvil", get(:relation).body.strip
  end

  def test_a_lazy_relation_nested_in_a_fetch_result_is_caught_when_the_template_loads_it
    assert_guard_raises(UndeclaredQuery) { get(:nested_relation) }
  end

  def test_implicit_templates_and_ordinary_render_calls_are_guarded
    assert_guard_raises(UndeclaredQuery) { get(:implicit_query) }
    assert_raises(UndeclaredQuery) { get(:lazy_argument) }
  end

  def test_arguments_evaluated_before_render_are_outside_the_guard_unless_the_block_form_is_used
    assert_equal 200, get(:eager_argument).status
    assert_equal %w[anvil], JSON.parse(get(:block).body)
    assert_raises(UndeclaredQuery) { get(:block_query) }
  end

  def test_the_guard_ignores_io_that_is_not_active_record
    assert_equal 200, get(:block_io).status
  end

  def test_the_guard_only_runs_in_development_and_test
    Rails.env = "production"

    assert_equal 1, ViewGraph::RenderGuard.check("catalog/index") { Widget.count }
    assert_kind_of ViewGraph, ViewGraph::RenderGuard.check("catalog/index") { ViewGraph.start }
  ensure
    Rails.env = "test"
  end
end
