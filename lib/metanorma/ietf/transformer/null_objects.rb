# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      module NullObjects
        # Null object for missing bibdata.
        class NullBibdata
          def doctype; nil end
          def docnumber; nil end
          def title; nil end
          def language; nil end
          def docidentifier; nil end
          def ext; NullExt.new end
          def contributor; nil end
          def date; nil end
          def abstract; nil end
          def keyword; nil end
          def relation; nil end
          def series; nil end
          def source; nil end
          def version; nil end
          def status; nil end
        end

        # Null object for missing bibdata ext.
        class NullExt
          def doctype; nil end
          def stream; nil end
          def ipr; nil end
          def consensus; nil end
          def area; nil end
          def pi; nil end
          def flavor; nil end
          def sym_refs; nil end
          def toc_include; nil end
          def sort_refs; nil end
          def toc_depth; nil end
          def index_include; nil end
          def ipr_extract; nil end
          def show_on_front_page; nil end
        end
      end
    end
  end
end
