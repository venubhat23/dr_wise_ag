# Backs the client Select2 search box on the Life / Health / Motor / Other
# insurance list pages (admin/shared/_policy_customer_search).
#
# The box submits a single `search` param holding either "customer:<id>" (a
# client picked from the dropdown, matched exactly) or free text (policy number,
# company, ...). Using one param means tabs, pagination, per-page, downloads and
# the page cache keys all carry the picked client without extra work.
module PolicyCustomerSearch
  extend ActiveSupport::Concern

  CUSTOMER_SEARCH_PATTERN = /\Acustomer:(\d{1,18})\z/
  CUSTOMER_LOOKUP_PER_PAGE = 30

  included do
    helper_method :searched_customer_id
  end

  private

  def searched_customer_id
    params[:search].to_s[CUSTOMER_SEARCH_PATTERN, 1]&.to_i
  end

  # Narrows scope to the picked client; free text goes to the given block.
  def apply_policy_search(scope)
    return scope if params[:search].blank?
    return scope.where(customer_id: searched_customer_id) if searched_customer_id

    yield scope
  end

  # Select2 JSON: one page of the clients who have a policy in `policies`.
  # Select2 requests further pages as the dropdown is scrolled.
  def render_policy_customer_lookup(policies)
    page = [params[:page].to_i, 1].max
    rows = Customer.where(id: policies.select(:customer_id))
                   .search_customers(params[:term].to_s)
                   .order(Arel.sql("LOWER(COALESCE(NULLIF(first_name, ''), company_name)), LOWER(last_name), id"))
                   .offset((page - 1) * CUSTOMER_LOOKUP_PER_PAGE)
                   .limit(CUSTOMER_LOOKUP_PER_PAGE + 1)
                   .pluck(:id, :customer_type, :first_name, :middle_name, :last_name, :company_name, :mobile)

    results = rows.first(CUSTOMER_LOOKUP_PER_PAGE).map do |id, type, first, middle, last, company, mobile|
      person = [first, middle, last].compact_blank.join(' ')
      name = type == 'corporate' ? company.presence || person : person.presence || company
      { id: "customer:#{id}", text: [name.presence || "Client ##{id}", mobile.presence].compact.join(' · ') }
    end

    render json: { results: results, pagination: { more: rows.size > CUSTOMER_LOOKUP_PER_PAGE } }
  end
end
