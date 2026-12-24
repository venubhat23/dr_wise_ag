# In-process cache for small, hot, non-critical values (sidebar badges, filter
# dropdowns, page size). Rails.cache is Solid Cache, i.e. rows in the remote
# Postgres, so every read there costs a full DB round trip; a hit here costs none.
#
# Each web process has its own copy: `delete` only clears the current process,
# others catch up when `expires_in` passes. Keep TTLs short, and keep anything that
# must be consistent between processes (cache generations, money) out of here.
module HotCache
  class << self
    attr_writer :store

    # Tests roll their rows back, so nothing may be remembered between them.
    def store
      @store ||= Rails.env.test? ? ActiveSupport::Cache::NullStore.new : ActiveSupport::Cache::MemoryStore.new(size: 32.megabytes)
    end

    delegate :fetch, :delete, :delete_multi, :clear, to: :store
  end
end
