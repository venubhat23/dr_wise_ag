# Bulk delete for Affiliates (SubAgent), Ambassadors (Distributor) and Investors.
#
#   svc = BulkDeleteService.new(:sub_agent, [1, 2, 3])
#   svc.preview   # => { targets: [...], groups: [{ label:, action: 'delete'|'unlink', count:, samples: [...] }] }
#   svc.execute!  # => deletes/unlinks everything shown in the preview, then the targets, in one transaction
#
# Cascade rules (agreed with the user 2026-12-16):
#   * Affiliate  -> its customers (and everything a customer owns: policies, family, documents...),
#                   policies tagged with the affiliate, leads, helpdesk tickets, wallet, withdrawals,
#                   subscriptions, notifications, ambassador assignment, its login User — all DELETED.
#   * Ambassador / Investor -> own records (documents, payouts, wallet, subscriptions, leads, login User)
#                   DELETED; affiliates / ambassadors under them and customer policies tagged with them
#                   are only UNLINKED (foreign key set to NULL), never deleted.
class BulkDeleteService
  SAMPLE_LIMIT = 8
  POLICY_MODELS = {
    'health' => 'HealthInsurance',
    'life'   => 'LifeInsurance',
    'motor'  => 'MotorInsurance',
    'other'  => 'OtherInsurance'
  }.freeze

  KINDS = {
    sub_agent:   { model: 'SubAgent',    label: 'Affiliate',  user_type: 'sub_agent' },
    distributor: { model: 'Distributor', label: 'Ambassador', user_type: 'ambassador' },
    investor:    { model: 'Investor',    label: 'Investor',   user_type: 'investor' }
  }.freeze

  attr_reader :kind, :records

  def initialize(kind, ids)
    @kind = kind.to_sym
    raise ArgumentError, "Unknown kind #{kind}" unless KINDS.key?(@kind)

    @records = model.where(id: Array(ids).map(&:to_i).uniq).to_a
  end

  def model
    KINDS[kind][:model].constantize
  end

  def label
    KINDS[kind][:label]
  end

  def ids
    records.map(&:id)
  end

  def preview
    {
      kind: kind,
      label: label,
      targets: records.map { |r| { id: r.id, name: name_of(r) } },
      groups: groups.filter_map do |g|
        count = g[:scope].count
        next if count.zero?

        { label: g[:label], action: g[:action].to_s, count: count,
          samples: g[:scope].limit(SAMPLE_LIMIT).map { |r| describe(r) } }
      end
    }
  end

  # Returns the number of target records deleted.
  def execute!
    return 0 if records.empty?

    ActiveRecord::Base.transaction do
      groups.each do |g|
        case g[:action]
        when :unlink then g[:scope].update_all(g[:column] => nil)
        when :delete
          g[:before]&.call(g[:scope])
          g[:scope].find_each(&:destroy!)
        end
      end
      records.each { |r| r.reload.destroy! }
    end
    records.size
  end

  private

  # Ordered: children before parents so foreign keys never block a delete.
  def groups
    @groups ||= send("#{kind}_groups")
  end

  def sub_agent_groups
    customer_ids = Customer.where(sub_agent_id: ids).pluck(:id)
    customer_scope = Customer.where(id: customer_ids)

    list = []
    list << del('Leads', Lead.where(affiliate_id: ids))
    list << del('Helpdesk tickets', HelpdeskTicket.where(sub_agent_id: ids).or(HelpdeskTicket.where(customer_id: customer_ids)))
    list << del('Client services', ClientService.where(sub_agent_id: ids).where.not(customer_id: customer_ids))
    list << del('Mutual funds', MutualFund.where(sub_agent_id: ids).where.not(customer_id: customer_ids))
    POLICY_MODELS.each do |ptype, klass|
      scope = klass.constantize.where(sub_agent_id: ids)
      list << del("#{ptype.capitalize} policies (other customers, sold by this affiliate)", scope.where.not(customer_id: customer_ids))
    end
    list << del('Commission payout records of deleted policies', commission_payouts_for(
      POLICY_MODELS.to_h { |ptype, klass|
        k = klass.constantize
        [ptype, k.where(sub_agent_id: ids).or(k.where(customer_id: customer_ids)).pluck(:id)]
      }
    ))
    list += customer_children_groups(customer_ids)
    list << del('Customers (with all their policies, family members & documents)', customer_scope)
    list += common_groups('SubAgent')
    list << unlink('Wallet holds triggered by this affiliate', WalletHold.where(trigger_sub_agent_id: ids), :trigger_sub_agent_id)
    list << del('Ambassador assignment', DistributorAssignment.where(sub_agent_id: ids))
    list << del('KYC documents', SubAgentDocument.where(sub_agent_id: ids))
    list << del('Notifications', Notification.where(recipient_type: 'SubAgent', recipient_id: ids))
    list += login_user_groups
    list.compact
  end

  def distributor_groups
    list = []
    list << del('Payout records', DistributorPayout.where(distributor_id: ids))
    list << del('Leads', Lead.where(ambassador_id: ids))
    list << del('Affiliate assignments', DistributorAssignment.where(distributor_id: ids))
    list << unlink('Affiliates (kept, ambassador link removed)', SubAgent.where(distributor_id: ids), :distributor_id)
    POLICY_MODELS.each do |ptype, klass|
      list << unlink("#{ptype.capitalize} policies (kept, ambassador link removed)", klass.constantize.where(distributor_id: ids), :distributor_id)
    end
    list << unlink('Mutual funds (kept, ambassador link removed)', MutualFund.where(distributor_id: ids), :distributor_id)
    list << unlink('Client services (kept, ambassador link removed)', ClientService.where(distributor_id: ids), :distributor_id)
    list += common_groups('Distributor')
    list << del('KYC documents', DistributorDocument.where(distributor_id: ids))
    list << del('Notifications', Notification.where(recipient_type: 'Distributor', recipient_id: ids))
    list += login_user_groups
    list.compact
  end

  def investor_groups
    list = []
    list << del('Yearly payouts', InvestorYearlyPayout.where(investor_id: ids))
    list << del('Investor documents', InvestorDocument.where(investor_id: ids))
    list << unlink('Ambassadors (kept, investor link removed)', Distributor.where(investor_id: ids), :investor_id)
    POLICY_MODELS.each do |ptype, klass|
      list << unlink("#{ptype.capitalize} policies (kept, investor link removed)", klass.constantize.where(investor_id: ids), :investor_id)
    end
    list += login_user_groups
    list.compact
  end

  # Wallet, withdrawals, subscriptions — polymorphic, shared by affiliate and ambassador.
  def common_groups(type)
    [
      del('Withdrawal requests', WithdrawalRequest.where(owner_type: type, owner_id: ids)),
      del('Wallets (with transactions & holds)', Wallet.where(owner_type: type, owner_id: ids)),
      del('Subscriptions', Subscription.where(subscriber_type: type, subscriber_id: ids)),
      del('Older subscriptions', OlderSubscription.where(subscriber_type: type, subscriber_id: ids))
    ]
  end

  # Things hanging off the customers being deleted that Customer#destroy does not clean up itself.
  def customer_children_groups(customer_ids)
    return [] if customer_ids.empty?

    [
      del('Customer notifications', Notification.where(recipient_type: 'Customer', recipient_id: customer_ids)),
      del('Customer client services', ClientService.where(customer_id: customer_ids)),
      del('Customer tax services', TaxService.where(customer_id: customer_ids)),
      del('Customer travel packages', TravelPackage.where(customer_id: customer_ids))
    ]
  end

  def commission_payouts_for(policy_ids_by_type)
    parts = policy_ids_by_type.select { |_, pids| pids.any? }
                              .map { |ptype, pids| CommissionPayout.where(policy_type: ptype, policy_id: pids) }
    parts.empty? ? CommissionPayout.none : parts.reduce(:or)
  end

  # Login User rows created for these people (matched by email + type; never admins).
  # Their own sessions/history go with them; rows they only touched (created_by etc.) are unlinked.
  def login_users
    emails = records.map(&:email).compact_blank.map(&:downcase)
    return User.none if emails.empty?

    User.where('LOWER(email) IN (?)', emails).where(user_type: KINDS[kind][:user_type])
  end

  def login_user_groups
    users = login_users
    [
      del('Policies created by these login accounts', Policy.where(user_id: users.select(:id))),
      { label: 'Login accounts', action: :delete, scope: users, before: method(:clean_user_refs) }
    ]
  end

  def clean_user_refs(users)
    uids = users.pluck(:id)
    return if uids.empty?

    conn = ActiveRecord::Base.connection
    list = uids.join(',')
    %w[user_sessions session_activities ai_report_histories].each do |t|
      conn.execute("DELETE FROM #{t} WHERE user_id IN (#{list})") if conn.table_exists?(t)
    end
    { 'appointments' => 'created_by_id', 'client_requests' => 'resolved_by_id',
      'investor_yearly_payouts' => 'paid_by_id' }.each do |t, col|
      conn.execute("UPDATE #{t} SET #{col} = NULL WHERE #{col} IN (#{list})") if conn.column_exists?(t, col)
    end
  end

  def del(label, scope)
    { label: label, action: :delete, scope: scope }
  end

  def unlink(label, scope, column)
    { label: label, action: :unlink, scope: scope, column: column }
  end

  def name_of(record)
    record.respond_to?(:display_name) ? record.display_name.presence || "##{record.id}" : "##{record.id}"
  end

  def describe(record)
    extra = %i[policy_number name display_name full_name lead_id email mobile title].lazy
              .select { |m| record.respond_to?(m) }
              .map { |m| record.public_send(m).presence }
              .find(&:itself)
    [ "##{record.id}", extra ].compact.join(' · ')
  rescue StandardError
    "##{record.id}"
  end
end
