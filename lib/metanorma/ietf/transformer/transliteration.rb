# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      # Pure-string ASCII transliteration for the RFC XML v3 ascii*
      # attributes. Uses Unicode NFKD decomposition for accented letters and
      # an explicit table for characters that do not decompose to ASCII.
      module Transliteration
        APPROXIMATIONS = {
          "ß" => "ss", "ẞ" => "SS",
          "Æ" => "AE", "æ" => "ae",
          "Œ" => "OE", "œ" => "oe",
          "Ø" => "O", "ø" => "o",
          "Ł" => "L", "ł" => "l",
          "Đ" => "D", "đ" => "d",
          "Ð" => "D", "ð" => "d",
          "Þ" => "Th", "þ" => "th",
          "Ŋ" => "NG", "ŋ" => "ng",
          "ı" => "i",
          "—" => "--", "–" => "-",
          "“" => '"', "”" => '"', "‘" => "'", "’" => "'",
          "…" => "...", "×" => "x", "©" => "(c)", "®" => "(r)", "™" => "",
        }.freeze

        COMBINING_MARK = /\p{Mn}/
        NON_ASCII = /[^\x00-\x7F]/

        module_function

        def transliterate(text)
          return text unless text.is_a?(String)
          return text if text.ascii_only?

          text.unicode_normalize(:nfkd)
            .gsub(COMBINING_MARK, "")
            .gsub(NON_ASCII) { |char| APPROXIMATIONS.fetch(char, "?") }
        end
      end
    end
  end
end
