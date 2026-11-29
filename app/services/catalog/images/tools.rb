require "open3"

# Recorte e montagem das fotos reais (bin/catalog_images.py, rembg + Pillow, no venv REMBG_PYTHON). Sem custo por foto.
module Catalog
  module Images
    module Tools
      class Error < StandardError; end

      SCRIPT = Rails.root.join("bin/catalog_images.py").to_s
      TIMEOUT = 180

      module_function

      # => PNG com transparência (só o produto)
      def cutout(bytes) = run("cutout", input: bytes, ext: "png")

      # recorte (PNG) => JPG 1200×1200 em fundo branco puro com sombra suave
      def white(png) = run("white", input: png, input_ext: "png", ext: "jpg")

      # => { "delta_e" => Float, ... } diferença de cor média do produto entre a foto real e a gerada
      def color(ref_bytes, gen_bytes)
        Dir.mktmpdir do |dir|
          a, b = File.join(dir, "ref.img"), File.join(dir, "gen.img")
          File.binwrite(a, ref_bytes)
          File.binwrite(b, gen_bytes)
          JSON.parse(exec!("color", a, b))
        end
      end

      ART = Rails.root.join("bin/catalog_art.py").to_s

      # kit: parts = [ { png:, qty:, scale: } ] (recortes dos componentes) => PNG com transparência do kit montado
      def compose(parts)
        Dir.mktmpdir do |dir|
          spec = parts.each_with_index.map do |p, i|
            path = File.join(dir, "p#{i}.png")
            File.binwrite(path, p[:png])
            { path: path, qty: p[:qty], scale: p[:scale] }
          end
          File.write(File.join(dir, "spec.json"), { parts: spec }.to_json)
          exec_script!(ART, "compose", File.join(dir, "spec.json"), File.join(dir, "out.png"))
          File.binread(File.join(dir, "out.png"))
        end
      end

      # arte com texto: png = recorte do produto; spec = { kind:, title:, support:, items:, accent:, measures:, points: };
      # background = cenário (bytes); parts = [ { png:, label:, qty: } ] (kit) => [jpg, accent, problemas da conferência]
      def art(png, spec, background: nil, parts: [])
        Dir.mktmpdir do |dir|
          File.binwrite(File.join(dir, "p.png"), png)
          full = spec.merge(product: File.join(dir, "p.png"))
          if background
            File.binwrite(File.join(dir, "bg.img"), background)
            full[:background] = File.join(dir, "bg.img")
          end
          full[:parts] = parts.each_with_index.map do |pt, i|
            File.binwrite(File.join(dir, "part#{i}.png"), pt[:png])
            { png: File.join(dir, "part#{i}.png"), label: pt[:label], qty: pt[:qty] }
          end
          File.write(File.join(dir, "spec.json"), full.to_json)
          out = JSON.parse(exec_script!(ART, "art", File.join(dir, "spec.json"), File.join(dir, "out.jpg")).lines.last.to_s)
          [ File.binread(File.join(dir, "out.jpg")), out["accent"], Array(out["problems"]) ]
        end
      end

      def run(cmd, input:, ext:, input_ext: "img")
        Dir.mktmpdir do |dir|
          src, dst = File.join(dir, "in.#{input_ext}"), File.join(dir, "out.#{ext}")
          File.binwrite(src, input)
          exec!(cmd, src, dst)
          File.binread(dst)
        end
      end

      def exec!(*args) = exec_script!(SCRIPT, *args)

      def exec_script!(script, *args)
        python = ENV.fetch("REMBG_PYTHON", "/opt/rembg/bin/python")
        out, err, status = Timeout.timeout(TIMEOUT) { Open3.capture3(python, script, *args) }
        raise Error, "falha ao tratar a imagem (#{args.first}): #{err.to_s.lines.last.to_s.strip.first(200)}" unless status.success?

        out
      rescue Timeout::Error
        raise Error, "o recorte da imagem demorou demais"
      end
    end
  end
end
