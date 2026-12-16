# Bulk delete with dependent-record preview for admin index pages (see BulkDeleteService).
#   include BulkDeletable
#   bulk_deletable :sub_agent, permission: 'sub_agents', index_path: :admin_sub_agents_path
module BulkDeletable
  extend ActiveSupport::Concern

  MAX_BULK = 200

  class_methods do
    def bulk_deletable(kind, permission:, index_path:)
      define_method(:bulk_delete_kind) { kind }
      define_method(:bulk_delete_permission) { permission }
      define_method(:bulk_delete_index_path) { send(index_path) }
      private :bulk_delete_kind, :bulk_delete_permission, :bulk_delete_index_path
    end
  end

  # POST /admin/<resource>/bulk_delete_preview (JSON)
  def bulk_delete_preview
    return render(json: { error: 'You do not have permission to delete.' }, status: :forbidden) unless bulk_delete_allowed?

    render json: BulkDeleteService.new(bulk_delete_kind, bulk_delete_ids).preview
  rescue StandardError => e
    Rails.logger.error "[BulkDelete] preview failed: #{e.class} #{e.message}"
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # DELETE /admin/<resource>/bulk_destroy
  # The modal sends this as JSON (shows a loader, then reloads the page); a plain
  # form post still gets the old redirect.
  def bulk_destroy
    return bulk_destroy_finish(false, 'You do not have permission to delete.', :forbidden) unless bulk_delete_allowed?

    svc = BulkDeleteService.new(bulk_delete_kind, bulk_delete_ids)
    count = svc.execute!
    Rails.logger.info "[BulkDelete] #{current_user&.email} deleted #{svc.label} ids=#{svc.ids.inspect}"
    bulk_destroy_finish(true, "#{count} #{svc.label.downcase}(s) and their dependent records were deleted.", :ok, count: count)
  rescue StandardError => e
    Rails.logger.error "[BulkDelete] failed: #{e.class} #{e.message}\n#{Array(e.backtrace).first(5).join("\n")}"
    bulk_destroy_finish(false, "Bulk delete failed — nothing was deleted: #{e.message}", :unprocessable_entity)
  end

  private

  def bulk_destroy_finish(ok, message, status, extra = {})
    respond_to do |format|
      format.json do
        flash[:notice] = message if ok # shown on the page after the JS reload
        render json: { ok: ok, message: message }.merge(extra), status: status
      end
      format.any { redirect_to bulk_delete_index_path, (ok ? :notice : :alert) => message }
    end
  end

  def bulk_delete_ids
    Array(params[:ids]).map(&:to_i).select(&:positive?).uniq.first(MAX_BULK)
  end

  def bulk_delete_allowed?
    helpers.can_delete?(bulk_delete_permission)
  end
end
