# DC-e emitida pelo Lunna para um envio (carrinho) da conta CPF (28/12/2026). Ver Ml::Dce.
class MlDceEmission < ApplicationRecord
  belongs_to :company
  belongs_to :ml_account
  belongs_to :user, optional: true

  STATUSES = %w[processando emitida erro].freeze
  validates :status, inclusion: { in: STATUSES }

  # Bloqueia nova emissão do mesmo envio: emitida ou em andamento (a que deu erro pode ser tentada de novo).
  scope :blocking, -> { where(status: %w[processando emitida]) }
  scope :for_orders, lambda { |ids|
    where("EXISTS (SELECT 1 FROM jsonb_array_elements_text(ml_dce_emissions.order_ids) e WHERE e = ANY (ARRAY[?]::text[]))",
          Array(ids).map(&:to_s))
  }

  def dce_document = Array(documents).find { |d| d["document_type"] == "DCE" }

  # Arquivos para baixar pelo Lunna: DC-e e CT-e, em PDF e XML.
  def files
    Array(documents).flat_map do |doc|
      Array(doc["files"]).filter_map do |f|
        next unless %w[pdf xml].include?(f["format"])

        { document: doc["document_type"], key: doc["dce_key"], format: f["format"] }
      end
    end
  end

  def summary
    { id: id, status: status, order_ids: order_ids, ml_status: ml_status, dce_key: dce_key, error: error,
      files: files, at: emitted_at || updated_at }
  end
end
