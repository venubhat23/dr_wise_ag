module DigitalCardsHelper
  def digital_card_qr_svg(url)
    RQRCode::QRCode.new(url).as_svg(viewbox: true, use_path: true, module_size: 6, offset: 12, fill: 'ffffff').html_safe
  end

  # wa.me link. Without a number WhatsApp lets the sender pick the chat.
  def whatsapp_link(text, mobile = nil)
    "https://wa.me/#{"91#{mobile}" if mobile}?#{{ text: text }.to_query}"
  end
end
