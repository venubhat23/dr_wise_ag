class Admin::DigitalCardsController < Admin::ApplicationController
  include ConfigurablePagination
  helper DigitalCardsHelper

  before_action -> { require_permission(:can_view?) }, only: [:index, :show, :qr]
  before_action -> { require_permission(:can_edit?) }, only: [:toggle, :regenerate]
  before_action :set_card, except: :index

  # GET /admin/digital_cards
  def index
    disabled_ids = DigitalCard.where(active: false).select(:sub_agent_id)
    @total_cards = SubAgent.truly_active.count
    @disabled_cards = SubAgent.truly_active.where(id: disabled_ids).count
    @total_views = DigitalCard.sum(:views_count)

    scope = SubAgent.truly_active
    scope = scope.where(id: disabled_ids) if params[:status] == 'disabled'
    scope = scope.where.not(id: disabled_ids) if params[:status] == 'enabled'
    scope = scope.search_by_name_mobile_email(params[:search].strip) if params[:search].to_s.strip.length >= 3
    @affiliates = paginate_records(scope.order(created_at: :desc), scope.count)

    # Active affiliates get their card the first time they are listed.
    ids = @affiliates.map(&:id)
    DigitalCard.ensure_for(ids)
    @cards = DigitalCard.where(sub_agent_id: ids).includes(:sub_agent).index_by(&:sub_agent_id)
  end

  # GET /admin/digital_cards/:id
  def show
    @enquiries = Lead.where(affiliate_id: @affiliate.id).where('notes LIKE ?', 'Enquiry from digital card%')
    @enquiry_count = @enquiries.count
    @enquiries = @enquiries.order(created_at: :desc).limit(10)
  end

  # GET /admin/digital_cards/:id/qr  (PNG download)
  def qr
    png = RQRCode::QRCode.new(@card_url).as_png(size: 800, border_modules: 4)
    send_data png.to_s, type: 'image/png', filename: "#{@affiliate.referral_code || "card-#{@card.id}"}-qr.png"
  end

  # PATCH /admin/digital_cards/:id/toggle
  def toggle
    @card.update!(active: !@card.active?)
    redirect_to admin_digital_card_path(@card), notice: "Card #{@card.active? ? 'enabled' : 'disabled'}."
  end

  # POST /admin/digital_cards/:id/regenerate
  def regenerate
    @card.regenerate_token!
    redirect_to admin_digital_card_path(@card), notice: 'New link created. The old link and QR code no longer work.'
  end

  private

  def set_card
    @card = DigitalCard.includes(:sub_agent).find(params[:id])
    @affiliate = @card.sub_agent
    @card_url = digital_card_url(@card.token)
  end

  def require_permission(check)
    return if public_send(check, 'digital_cards')

    redirect_to root_path, alert: 'You do not have permission to do that.'
  end
end
