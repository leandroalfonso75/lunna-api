# Aceite do contrato de assinatura e da política de privacidade no "Criar conta" (23/12/2026): data e hora, versão,
# usuário, empresa, IP e navegador, para provar o aceite (contrato, Cláusula 3.2).
class CreateTermsAcceptances < ActiveRecord::Migration[8.1]
  def change
    create_table :terms_acceptances do |t|
      t.references :company, type: :uuid, foreign_key: { on_delete: :nullify } # a prova do aceite fica mesmo se a conta for excluída
      t.references :user, type: :uuid, foreign_key: { on_delete: :nullify }
      t.string :email, null: false
      t.string :terms_version, null: false
      t.string :privacy_version, null: false
      t.datetime :accepted_at, null: false
      t.string :ip
      t.string :user_agent
      t.timestamps
    end
  end
end
