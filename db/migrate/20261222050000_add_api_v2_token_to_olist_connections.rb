# Token da API v2 do Olist (22/12/2026): a API v3 (OAuth) não cria notas fiscais; a v2 cria a nota de devolução.
class AddApiV2TokenToOlistConnections < ActiveRecord::Migration[8.1]
  def change
    add_column :olist_connections, :api_v2_token, :text
    add_column :olist_connections, :api_v2_status, :string
    add_column :olist_connections, :api_v2_account, :string
    add_column :olist_connections, :api_v2_checked_at, :datetime
  end
end
