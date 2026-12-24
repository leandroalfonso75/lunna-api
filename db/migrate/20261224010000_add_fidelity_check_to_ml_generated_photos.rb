# Conferência de fidelidade nas fotos geradas para anúncios existentes (24/12/2026): o resultado da conferência e
# quantas tentativas a imagem levou ficam gravados com a foto.
class AddFidelityCheckToMlGeneratedPhotos < ActiveRecord::Migration[8.1]
  def change
    add_column :ml_generated_photos, :check, :jsonb, null: false, default: {}
    add_column :ml_generated_photos, :attempts, :integer, null: false, default: 1
  end
end
