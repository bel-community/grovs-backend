require "test_helper"

class TrackingSourceTest < ActiveSupport::TestCase
  fixtures :instances, :projects, :domains, :redirect_configs, :links

  setup do
    @social = TrackingSource.create!(name: "social", kind: "marketing")
    @job_offer = TrackingSource.create!(name: "job_offer", kind: "product")
    @ig = TrackingSource.create!(name: "ig-bel", same_as: @social)
  end

  test "a source has a kind or a same_as source, never both nor neither" do
    assert_not TrackingSource.new(name: "both", kind: "marketing", same_as: @social).valid?
    assert_not TrackingSource.new(name: "neither").valid?
    assert_not TrackingSource.new(name: "odd", kind: "organic").valid?
  end

  test "same_as points to a source with its own kind" do
    source = TrackingSource.new(name: "insta", same_as: @ig)
    assert_not source.valid?
    assert_includes source.errors[:same_as], "is the same as another source"
  end

  test "a source others are the same as can't become an equivalent" do
    @social.assign_attributes(kind: nil, same_as: @job_offer)
    assert_not @social.valid?
  end

  test "a source others are the same as can't be deleted" do
    assert_not @social.destroy
    assert TrackingSource.exists?(@social.id)
  end

  test "names are unique and kept exactly as links write them" do
    assert_equal "paid ", TrackingSource.create!(name: "paid ", kind: "marketing").name
    assert_not TrackingSource.new(name: "social", kind: "test").valid?
  end

  test "the catalog resolves kind and label, and unknown names as unclassified" do
    catalog = TrackingSource.catalog
    assert_equal ["marketing", "social"], catalog.resolve("ig-bel").to_a
    assert_equal ["product", "job_offer"], catalog.resolve("job_offer").to_a
    assert_equal ["unclassified", "meta_ads"], catalog.resolve("meta_ads").to_a
    assert_equal ["unclassified", nil], catalog.resolve(nil).to_a
  end

  test "filter_links narrows links by the kind of their source" do
    marketing = links(:basic_link)
    marketing.update!(tracking_source: "ig-bel")
    offer = links(:second_link)
    offer.update!(tracking_source: "job_offer")
    scope = Link.where(id: [marketing.id, offer.id, links(:no_custom_redirect_link).id])

    assert_equal [marketing.id], TrackingSource.filter_links(scope, ["marketing"]).pluck(:id)
    assert_equal [offer.id], TrackingSource.filter_links(scope, ["product"]).pluck(:id)
    assert_equal [links(:no_custom_redirect_link).id], TrackingSource.filter_links(scope, ["unclassified"]).pluck(:id)
    assert_equal [], TrackingSource.filter_links(scope, ["test"]).pluck(:id)
    assert_equal 3, TrackingSource.filter_links(scope, nil).count
    assert_equal 3, TrackingSource.filter_links(scope, ["bogus"]).count
  end
end
