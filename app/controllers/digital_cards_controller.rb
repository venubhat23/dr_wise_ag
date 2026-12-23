# Public affiliate digital card - no login. Only the fields rendered in
# digital_cards/_card are ever exposed (never PAN, Aadhaar, bank or address).
class DigitalCardsController < ApplicationController
  skip_before_action :authenticate_user!
  skip_load_and_authorize_resource
  layout false

  # Each accepted enquiry creates a lead and sends email, so cap it per visitor.
  rate_limit to: 5, within: 10.minutes, only: :enquire,
             with: -> { redirect_to digital_card_path(params[:token]), alert: 'Too many enquiries. Please try again after some time.' }

  before_action :set_card
  before_action { response.set_header('X-Robots-Tag', 'noindex, nofollow') }

  # GET /card/:token
  def show
    @card.record_view! unless current_user
  end

  # GET /card/:token/contact
  def contact
    send_data @card.to_vcard, type: 'text/vcard; charset=utf-8',
              filename: "#{@affiliate.display_name.parameterize.presence || 'contact'}.vcf"
  end

  # POST /card/:token/enquire
  def enquire
    # Hidden field real visitors never see; bots fill it in.
    return redirect_to(digital_card_path(@card.token), notice: thank_you) if params[:website].present?

    @enquiry = params.permit(:first_name, :last_name, :contact_number, :product, :message)
    @errors = enquiry_errors(@enquiry)

    if @errors.empty?
      lead = @card.build_enquiry(**@enquiry.to_h.symbolize_keys)
      if lead.save
        notify_affiliate(lead)
        return redirect_to(digital_card_path(@card.token), notice: thank_you)
      end
      @errors = ['Sorry, we could not send your enquiry. Please call or WhatsApp instead.']
      Rails.logger.error "Digital card enquiry failed for card #{@card.id}: #{lead.errors.full_messages.to_sentence}"
    end

    render :show, status: :unprocessable_entity
  end

  private

  # The app-wide "modern browsers only" gate would block customers opening the
  # link on older phones, so this public page opts out of it.
  def allow_browser(**); end

  def set_card
    @card = DigitalCard.includes(:sub_agent).find_by(token: params[:token].to_s)
    return render(:unavailable, status: :not_found) unless @card
    return render(:unavailable, status: :gone) unless @card.available?

    @affiliate = @card.sub_agent
    @card_url = digital_card_url(@card.token)
  end

  def enquiry_errors(enquiry)
    errors = []
    names = [enquiry[:first_name], enquiry[:last_name]].map { |n| n.to_s.squish }
    errors << 'Enter your first and last name using letters only' unless names.all? { |n| n.match?(/\A[a-zA-Z ]{1,50}\z/) }
    digits = enquiry[:contact_number].to_s.gsub(/\D/, '')
    errors << 'Enter a valid 10-digit mobile number' unless digits.match?(/\A(91)?[6-9]\d{9}\z/)
    errors << 'Choose a product' unless DigitalCard::ENQUIRY_PRODUCTS.key?(enquiry[:product])
    errors
  end

  # In-app message + email to the affiliate, same as every other new lead.
  def notify_affiliate(lead)
    SendLeadSubmittedEmailJob.perform_later(lead_id: lead.id)
  rescue => e
    Rails.logger.error "Failed to enqueue lead submitted email for Lead #{lead.id}: #{e.message}"
  end

  def thank_you
    'Thank you! Your enquiry has been sent. You will be contacted shortly.'
  end
end
