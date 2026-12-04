require "test_helper"
require_relative "auth_test_helper"

class TrackingSourcesApiTest < ActionDispatch::IntegrationTest
  include AuthTestHelper

  fixtures :instances, :users, :instance_roles, :projects, :domains, :redirect_configs, :links

  setup do
    @admin_headers = doorkeeper_headers_for(users(:admin_user))
    @member_headers = doorkeeper_headers_for(users(:member_user))
    @project = projects(:one)
    @social = TrackingSource.create!(name: "social", kind: "marketing")
  end

  test "index lists sources with their links and the sources that are not in the list" do
    links(:basic_link).update!(tracking_source: "social")
    links(:second_link).update!(tracking_source: "meta_ads")
    TrackingSource.create!(name: "ig-bel", same_as: @social)

    get "#{API_PREFIX}/tracking_sources", headers: @member_headers
    assert_response :ok
    json = JSON.parse(response.body)

    social = json["tracking_sources"].find { |s| s["name"] == "social" }
    assert_equal 1, social["links_count"]
    ig = json["tracking_sources"].find { |s| s["name"] == "ig-bel" }
    assert_equal ["marketing", "social", nil], ig.values_at("effective_kind", "same_as_name", "kind")
    assert_includes json["unclassified"], { "name" => "meta_ads", "links_count" => 1 }
  end

  test "an instance admin adds a source and makes another one the same as it" do
    post "#{API_PREFIX}/tracking_sources", params: { name: "paid", kind: "marketing" },
                                           headers: @admin_headers, as: :json
    assert_response :created
    paid_id = JSON.parse(response.body).dig("tracking_source", "id")

    post "#{API_PREFIX}/tracking_sources", params: { name: "meta_ads", same_as_id: paid_id },
                                           headers: @admin_headers, as: :json
    assert_response :created
    assert_equal "paid", JSON.parse(response.body).dig("tracking_source", "same_as_name")
  end

  test "a kind replaces same_as on update, and the other way around" do
    ig = TrackingSource.create!(name: "ig-bel", same_as: @social)

    patch "#{API_PREFIX}/tracking_sources/#{ig.id}", params: { kind: "test" }, headers: @admin_headers, as: :json
    assert_response :ok
    assert_equal ["test", nil], ig.reload.attributes.values_at("kind", "same_as_id")

    patch "#{API_PREFIX}/tracking_sources/#{ig.id}", params: { same_as_id: @social.id }, headers: @admin_headers, as: :json
    assert_response :ok
    assert_equal [nil, @social.id], ig.reload.attributes.values_at("kind", "same_as_id")
  end

  test "invalid changes return 422 with the reason" do
    post "#{API_PREFIX}/tracking_sources", params: { name: "social", kind: "marketing" },
                                           headers: @admin_headers, as: :json
    assert_response :unprocessable_entity
    assert_match(/taken/, JSON.parse(response.body)["error"])

    [{ kind: "marketing", same_as_id: @social.id }, { same_as_id: 0 }].each do |invalid|
      post "#{API_PREFIX}/tracking_sources", params: { name: "ig-bel", **invalid }, headers: @admin_headers, as: :json
      assert_response :unprocessable_entity
    end

    TrackingSource.create!(name: "ig-bel", same_as: @social)
    delete "#{API_PREFIX}/tracking_sources/#{@social.id}", headers: @admin_headers
    assert_response :unprocessable_entity
  end

  test "an empty source on a link update clears it" do
    link = links(:basic_link)
    link.update!(tracking_source: "social")
    patch "#{API_PREFIX}/projects/#{@project.id}/links/#{link.id}", params: { tracking_source: "" }, headers: @admin_headers
    assert_response :ok
    assert_nil link.reload.tracking_source
  end

  test "an admin deletes a source" do
    delete "#{API_PREFIX}/tracking_sources/#{@social.id}", headers: @admin_headers
    assert_response :no_content
    assert_not TrackingSource.exists?(@social.id)
  end

  test "members read but can't change the list" do
    post "#{API_PREFIX}/tracking_sources", params: { name: "paid", kind: "marketing" },
                                           headers: @member_headers, as: :json
    assert_response :forbidden
    patch "#{API_PREFIX}/tracking_sources/#{@social.id}", params: { kind: "test" }, headers: @member_headers, as: :json
    assert_response :forbidden
    delete "#{API_PREFIX}/tracking_sources/#{@social.id}", headers: @member_headers
    assert_response :forbidden
    assert_equal "marketing", @social.reload.kind
  end

  test "without auth returns 401" do
    get "#{API_PREFIX}/tracking_sources", headers: api_headers
    assert_response :unauthorized
  end

  test "search_v2 filters by source kind and returns each link's kind and label" do
    TrackingSource.create!(name: "ig-bel", same_as: @social)
    TrackingSource.create!(name: "job_offer", kind: "product")
    marketing = links(:basic_link)
    marketing.update!(tracking_source: "ig-bel")
    offer = links(:no_custom_redirect_link)
    offer.update!(tracking_source: "job_offer", sdk_generated: false, active: true)

    body = { active: true, sdk: false, page: 1, per_page: 50, start_date: "2026-01-01T00:00:00.000Z",
             sort_by: "updated_at", source_kinds: ["marketing"] }
    post "#{API_PREFIX}/projects/#{@project.id}/links/search_v2", params: body, headers: @admin_headers, as: :json
    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal [marketing.id], json["links"].map { |l| l["id"] }
    assert_equal ["marketing", "social"], json["links"].first.values_at("source_kind", "source_label")

    post "#{API_PREFIX}/projects/#{@project.id}/links/search_v2",
         params: body.merge(source_kinds: ["product"]), headers: @admin_headers, as: :json
    assert_equal [offer.id], JSON.parse(response.body)["links"].map { |l| l["id"] }

    post "#{API_PREFIX}/projects/#{@project.id}/links/search_v2",
         params: body.except(:source_kinds), headers: @admin_headers, as: :json
    ids = JSON.parse(response.body)["links"].map { |l| l["id"] }
    assert_includes ids, marketing.id
    assert_includes ids, offer.id
  end

  test "tracking_values suggests mediums and campaigns used with a source, most used first" do
    links(:basic_link).update!(tracking_source: "social", tracking_medium: "instagram", tracking_campaign: "bio")
    links(:no_custom_redirect_link).update!(tracking_source: "social", tracking_medium: "instagram",
                                            tracking_campaign: nil, sdk_generated: false)

    get "#{API_PREFIX}/projects/#{@project.id}/links/tracking_values", params: { source: "social" }, headers: @admin_headers
    assert_response :ok
    assert_equal({ "mediums" => ["instagram"], "campaigns" => ["bio"] }, JSON.parse(response.body))
  end

  test "the server SDK lists the sources for the warehouse" do
    TrackingSource.create!(name: "ig-bel", same_as: @social)

    get "#{SDK_PREFIX}/tracking_sources", headers: server_sdk_headers_for(@project)
    assert_response :ok
    data = JSON.parse(response.body)["data"]
    assert_equal({ "name" => "ig-bel", "kind" => "marketing", "same_as" => "social" },
                 data.find { |s| s["name"] == "ig-bel" }.except("updated_at"))
  end
end
