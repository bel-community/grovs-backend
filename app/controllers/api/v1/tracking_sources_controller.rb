# The installation-wide list of link sources. Any dashboard member reads it;
# changing it takes an admin of at least one instance, since it applies to all.
class Api::V1::TrackingSourcesController < Api::V1::ProjectsBaseController
  include DashboardAuthorization
  wrap_parameters false
  before_action :doorkeeper_authorize!
  before_action :authorize_member, only: [:index]
  before_action :authorize_admin, only: [:create, :update, :destroy]
  before_action :load_source, only: [:update, :destroy]

  def index
    counts = Link.where(active: true, sdk_generated: false).group(:tracking_source).count
    sources = TrackingSource.includes(:same_as).order(:name).to_a
    listed = sources.map(&:name).to_set

    render json: {
      tracking_sources: sources.map { |s| serialize(s, counts) },
      unclassified: counts.reject { |name, _| name.blank? || listed.include?(name) }
                          .sort_by { |name, count| [-count, name] }
                          .map { |name, count| { name: name, links_count: count } }
    }
  end

  def create
    source = TrackingSource.new(source_params)
    save_and_render(source, :created)
  end

  def update
    @source.assign_attributes(source_params.except(:name))
    save_and_render(@source, :ok)
  end

  def destroy
    if @source.destroy
      Current.tracking_source_catalog = nil
      head :no_content
    else
      render json: { error: @source.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  private

  def save_and_render(source, status)
    if source.save
      Current.tracking_source_catalog = nil
      render json: { tracking_source: serialize(source.reload, links_counts_for(source)) }, status: status
    else
      render json: { error: source.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  def serialize(source, counts)
    {
      id: source.id,
      name: source.name,
      kind: source.kind,
      same_as_id: source.same_as_id,
      same_as_name: source.same_as&.name,
      effective_kind: source.effective_kind,
      links_count: counts.fetch(source.name, 0)
    }
  end

  def links_counts_for(source)
    { source.name => Link.where(active: true, sdk_generated: false, tracking_source: source.name).count }
  end

  def source_params
    permitted = params.permit(:name, :kind, :same_as_id)
    # Choosing a kind clears same_as and vice versa, so one PATCH switches between them.
    permitted[:same_as_id] = nil if permitted[:kind].present? && permitted[:same_as_id].blank?
    permitted[:kind] = nil if permitted[:same_as_id].present? && permitted[:kind].blank?
    permitted
  end

  def load_source
    @source = TrackingSource.find(params[:source_id])
  end

  def authorize_member
    return forbidden unless InstanceRole.exists?(user_id: current_user.id)

    skip_authorization
  end

  def authorize_admin
    return forbidden unless InstanceRole.exists?(user_id: current_user.id, role: Grovs::Roles::ADMIN)

    skip_authorization
  end

  def forbidden
    render json: { error: "Forbidden" }, status: :forbidden
  end
end
