# An affiliate's public digital visiting card, served at /card/:token.
# The token is random (not the guessable AFF###### referral code) so cards
# can't be enumerated to harvest affiliate contact details.
class DigitalCard < ApplicationRecord
  belongs_to :sub_agent

  # Products a visitor can enquire about: form value => [label, category, subcategory]
  ENQUIRY_PRODUCTS = {
    'life'          => ['Life Insurance', 'insurance', 'life'],
    'health'        => ['Health Insurance', 'insurance', 'health'],
    'motor'         => ['Motor Insurance', 'insurance', 'motor'],
    'general'       => ['General Insurance', 'insurance', 'general'],
    'mutual_fund'   => ['Mutual Fund', 'investments', 'mutual_fund'],
    'personal_loan' => ['Personal Loan', 'loans', 'personal'],
    'home_loan'     => ['Home Loan', 'loans', 'home'],
    'itr'           => ['ITR Filing', 'taxation', 'itr']
  }.freeze

  before_validation(on: :create) { self.token ||= self.class.new_token }
  validates :token, presence: true, uniqueness: true

  def self.new_token
    SecureRandom.base58(24)
  end

  # Creates cards for any of these affiliates that don't have one yet.
  def self.ensure_for(sub_agent_ids)
    missing = sub_agent_ids - where(sub_agent_id: sub_agent_ids).pluck(:sub_agent_id)
    return if missing.empty?

    insert_all(missing.map { |id| { sub_agent_id: id, token: new_token } }, unique_by: :sub_agent_id)
  end

  # What the public sees: switched on by admin AND the affiliate is in good standing.
  def available?
    unavailable_reason.nil?
  end

  def unavailable_reason
    if !active? then 'Card disabled'
    elsif !sub_agent.truly_active? then 'Affiliate inactive'
    elsif sub_agent.renewal_required? then 'Subscription expired'
    end
  end

  # Old links and printed QR codes stop working.
  def regenerate_token!
    update!(token: self.class.new_token)
  end

  def record_view!
    self.class.update_counters(id, views_count: 1)
  end

  # Unsaved lead for a visitor's enquiry, credited to this card's affiliate.
  def build_enquiry(first_name:, last_name:, contact_number:, product:, message: nil)
    _label, category, subcategory = ENQUIRY_PRODUCTS[product]
    first_name = first_name.to_s.squish
    last_name = last_name.to_s.squish

    Lead.new(
      name: "#{first_name} #{last_name}".strip,
      first_name: first_name,
      last_name: last_name,
      contact_number: contact_number,
      customer_type: 'individual',
      product_category: category,
      product_subcategory: subcategory,
      product_interest: subcategory,
      current_stage: 'lead_generated',
      stage_updated_at: Time.current,
      created_date: Date.current,
      lead_source: 'online',
      is_direct: false,
      affiliate_id: sub_agent_id,
      notes: ['Enquiry from digital card', message.to_s.strip.first(500).presence].compact.join(': ')
    )
  end

  def to_vcard
    agent = sub_agent
    mobile = agent.formatted_mobile
    lines = [
      'BEGIN:VCARD', 'VERSION:3.0',
      "N:#{vcard_escape(agent.last_name)};#{vcard_escape(agent.first_name)};#{vcard_escape(agent.middle_name)};;",
      "FN:#{vcard_escape(agent.full_name.squish)}"
    ]
    lines << "ORG:#{vcard_escape(agent.company_name)}" if agent.company_name.present?
    lines << 'TITLE:Insurance Advisor'
    lines << "TEL;TYPE=CELL:+91#{mobile}" unless mobile == 'N/A'
    lines << "EMAIL:#{vcard_escape(agent.email)}" if agent.email.present?
    lines << 'END:VCARD'
    lines.join("\r\n") + "\r\n"
  end

  private

  def vcard_escape(value)
    value.to_s.gsub(/[\\;,]/) { |c| "\\#{c}" }.gsub(/\R/, ' ')
  end
end
