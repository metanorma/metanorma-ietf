require "metanorma/presentation"

module Metanorma
  module Ietf
    module Presentation
    class Xref < Metanorma::Presentation::Xref
      def termnote_anchor_names(docxml)
        docxml.xpath(ns("//term[descendant::termnote]")).each do |t|
          c = Metanorma::Presentation::XrefGen::Counter.new
          notes = t.xpath(ns("./termnote"))
          notes.noblank.each do |n|
            idx = notes.size == 1 ? "" : " #{c.increment(n).print}"
            @anchors[n["id"]] =
              anchor_struct(idx, n, @labels["note_xref"], "note",
                            { container: true })
          end
        end
      end
    end
  end
end
end
