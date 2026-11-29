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

      def run(cmd, input:, ext:, input_ext: "img")
        Dir.mktmpdir do |dir|
          src, dst = File.join(dir, "in.#{input_ext}"), File.join(dir, "out.#{ext}")
          File.binwrite(src, input)
          exec!(cmd, src, dst)
          File.binread(dst)
        end
      end

      def exec!(*args)
        python = ENV.fetch("REMBG_PYTHON", "/opt/rembg/bin/python")
        out, err, status = Timeout.timeout(TIMEOUT) { Open3.capture3(python, SCRIPT, *args) }
        raise Error, "falha ao tratar a imagem (#{args.first}): #{err.to_s.lines.last.to_s.strip.first(200)}" unless status.success?

        out
      rescue Timeout::Error
        raise Error, "o recorte da imagem demorou demais"
      end
    end
  end
end
