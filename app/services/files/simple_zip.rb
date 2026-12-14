require "zlib"

# Zip simples, sem compressão ("store"), para baixar várias imagens num arquivo só (14/12/2026: "baixar todas" nas
# fotos geradas com IA). As imagens já vêm comprimidas (PNG/JPG/WEBP); nada de gem nova.
module Files
  class SimpleZip
    # entries: [[nome, bytes], ...] → bytes do .zip
    def self.build(entries)
      out = +"".b
      central = +"".b
      time = Time.current
      dos_time = (time.hour << 11) | (time.min << 5) | (time.sec / 2)
      dos_date = ((time.year - 1980) << 9) | (time.month << 5) | time.day
      entries.each do |name, data|
        name = name.to_s.b
        data = data.to_s.b
        crc = Zlib.crc32(data)
        offset = out.bytesize
        header = [ 0x04034b50, 20, 0x0800, 0, dos_time, dos_date, crc, data.bytesize, data.bytesize, name.bytesize, 0 ].pack("VvvvvvVVVvv")
        out << header << name << data
        central << [ 0x02014b50, 20, 20, 0x0800, 0, dos_time, dos_date, crc, data.bytesize, data.bytesize, name.bytesize, 0, 0, 0, 0, 0, offset ]
                     .pack("VvvvvvvVVVvvvvvVV") << name
      end
      cd_offset = out.bytesize
      out << central
      out << [ 0x06054b50, 0, 0, entries.size, entries.size, central.bytesize, cd_offset, 0 ].pack("VvvvvVVv")
      out
    end
  end
end
