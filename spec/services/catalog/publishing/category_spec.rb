require "rails_helper"

# Categoria do Anunciar e do Criar Produto com IA: a mesma fonte, a árvore real do Mercado Livre (18/12/2026).
RSpec.describe Catalog::Publishing::Category do
  let(:tree) do
    { "B" => [ "Beleza", nil, %w[R] ], "R" => [ "Rosto", "B", %w[BA PR OU] ], "BA" => [ "Bases Faciais", "R", [] ],
      "PR" => [ "Primer Facial", "R", [] ], "OU" => [ "Outros", "R", [] ] }
  end
  let(:predicted) { "OU" }
  let(:client) do
    instance_double(Ml::Client, root_categories: [ { "id" => "B", "name" => "Beleza" } ]).tap do |c|
      allow(c).to receive(:domain_discovery) { [ { "category_id" => predicted, "category_name" => tree[predicted].first, "domain_name" => "Maquiagem" } ] }
      allow(c).to receive(:category) do |id|
        path = []
        node = id
        while node
          path.unshift({ "id" => node, "name" => tree[node][0] })
          node = tree[node][1]
        end
        { "id" => id, "name" => tree[id][0], "path_from_root" => path, "children_categories" => tree[id][2].map { |k| { "id" => k, "name" => tree[k][0] } } }
      end
    end
  end
  let(:company) { create(:company) }

  it "caminho do cadastro só vale se existir inteiro no ML e for a última subcategoria" do
    expect(described_class.resolve_path(client, "Beleza > Rosto > Primer Facial")).to eq("PR")
    expect(described_class.resolve_path(client, "Beleza › Rosto › primer facial")).to eq("PR")
    expect(described_class.resolve_path(client, "Beleza > Rosto > Pó Facial")).to be_nil
    expect(described_class.resolve_path(client, "Beleza > Rosto")).to be_nil
  end

  it "a categoria do produto vem primeiro; 'Outros' continua disponível com as vizinhas para comparar" do
    product = company.catalog_products.create!(kind: "simple", name: "Pó Compacto", category: "Beleza > Rosto > Bases Faciais")
    list = described_class.suggest(client, "pó compacto", product: product)
    expect(list.map { |c| [ c[:id], c[:source] ] }).to eq([ %w[BA produto], %w[OU mercado_livre], %w[PR vizinha] ])
    expect(list.first).to include(name: "Bases Faciais", path: "Beleza › Rosto › Bases Faciais")
  end

  it "troca 'Outros' pela subcategoria com o nome do produto, e só por ela" do
    expect(described_class.suggest(client, "Primer Iluminador").first).to include(id: "PR", source: "vizinha")
    expect(described_class.suggest(client, "Pó Facial").first).to include(id: "OU") # não existe subcategoria de pó
  end
end
