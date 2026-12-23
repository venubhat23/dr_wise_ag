# Shareable digital visiting card per affiliate (see DigitalCard).
class CreateDigitalCards < ActiveRecord::Migration[8.0]
  def change
    create_table :digital_cards do |t|
      # Cascade in the DB so deleting an affiliate (single or bulk) never trips on its card.
      t.references :sub_agent, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :token, null: false, index: { unique: true }
      t.boolean :active, null: false, default: true
      t.integer :views_count, null: false, default: 0
      t.timestamps
    end
  end
end
