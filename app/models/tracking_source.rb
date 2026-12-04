# One entry of the installation-wide list of link sources (`links.tracking_source`).
# A source has its own kind, or is the same as another source and takes its kind
# and name. Links are never rewritten: the kind is resolved when a link is read.
class TrackingSource < ApplicationRecord
  KINDS = %w[marketing product test].freeze
  UNCLASSIFIED = "unclassified".freeze
  FILTER_KINDS = (KINDS + [UNCLASSIFIED]).freeze

  belongs_to :same_as, class_name: "TrackingSource", optional: true
  has_many :equivalents, class_name: "TrackingSource", foreign_key: :same_as_id,
                         inverse_of: :same_as, dependent: :restrict_with_error

  validates :name, presence: true, uniqueness: true, length: { maximum: 255 }
  validates :kind, inclusion: { in: KINDS }, allow_nil: true
  validate :kind_or_same_as
  validate :same_as_is_a_canonical_source

  def effective_kind = same_as ? same_as.kind : kind
  def label = same_as ? same_as.name : name

  # Memoized per request: every link of a page resolves against the same list.
  def self.catalog
    Current.tracking_source_catalog ||= Catalog.new(includes(:same_as).to_a)
  end

  # Narrows a links relation to the given kinds; nil or empty kinds means every link.
  def self.filter_links(scope, kinds)
    kinds = Array(kinds).map(&:to_s) & FILTER_KINDS
    return scope if kinds.empty?

    catalog = self.catalog
    clauses = []
    names = catalog.names_of_kinds(kinds - [UNCLASSIFIED])
    clauses << sanitize_sql_array(["links.tracking_source IN (?)", names]) if names.any?
    if kinds.include?(UNCLASSIFIED)
      clauses << if catalog.names.any?
                   sanitize_sql_array(["links.tracking_source IS NULL OR links.tracking_source NOT IN (?)", catalog.names])
                 else
                   "TRUE"
                 end
    end
    return scope.none if clauses.empty?

    scope.where(clauses.map { |c| "(#{c})" }.join(" OR "))
  end

  class Catalog
    Resolution = Struct.new(:kind, :label)

    def initialize(sources)
      @by_name = sources.to_h { |s| [s.name, Resolution.new(s.effective_kind, s.label)] }
    end

    def resolve(name)
      @by_name[name] || Resolution.new(UNCLASSIFIED, name)
    end

    def names = @by_name.keys

    def names_of_kinds(kinds)
      @by_name.select { |_, r| kinds.include?(r.kind) }.keys
    end
  end

  private

  def kind_or_same_as
    return if kind.present? ^ same_as_id.present?

    errors.add(:base, "A source has either a kind or a same_as source, not both")
  end

  def same_as_is_a_canonical_source
    return unless same_as_id
    return errors.add(:same_as, "does not exist") unless same_as

    errors.add(:same_as, "can't be itself") if same_as_id == id
    errors.add(:same_as, "is the same as another source") if same_as.same_as_id.present?
    errors.add(:same_as, "can't be set: other sources are the same as this one") if persisted? && equivalents.exists?
  end
end
