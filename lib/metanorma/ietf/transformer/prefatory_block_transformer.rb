# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      # Terms and definitions share the same prefatory block vocabulary.
      module PrefatoryBlockTransformer
        PROVISIONS = {
          "requirement" => :requirement,
          "recommendation" => :recommendation,
          "permission" => :permission,
        }.freeze

        PREFATORY_BLOCKS = PROVISIONS.merge(
          "p" => :paragraphs, "dl" => :definition_lists,
          "ul" => :unordered_lists, "ol" => :ordered_lists, "note" => :notes,
          "floating-title" => :floating_title, "form" => :form,
          "imagemap" => :imagemaps, "svgmap" => :svgmaps,
          "toc" => :toc_blocks, "termsource" => :term_sources
        ).freeze

        def each_mapped_child(node, mapping)
          children = mapping.transform_values do |attr|
            to_array(model_attr(node, attr)).dup
          end
          child_tags(node, children).each do |tag|
            child = children[tag]&.shift
            yield tag, child if child
          end
        end

        def child_tags(node, children)
          order = model_attr(node, :element_order)
          return order.map(&:element_tag) if order&.any?

          children.flat_map { |tag, items| [tag] * items.size }
        end

        def append_prefatory_blocks(section, node)
          track_element_order(section, :name, section.name) if section.name
          mapping = PREFATORY_BLOCKS
          mapping = mapping.merge("p" => :p) if node.respond_to?(:p)
          each_mapped_child(node, mapping) do |tag, child|
            append_prefatory_block(section, tag, child)
          end
        end

        def append_prefatory_block(section, tag, child)
          case tag
          when "floating-title", "termsource"
            append_prefatory_inline(section, tag, child)
          when "form" then append_form(section, child)
          when "imagemap", "svgmap" then append_map(section, child)
          when "toc" then append_prefatory_child(section, "ul", child.list)
          when *PROVISIONS.keys then append_provision(section, tag, child)
          else append_prefatory_child(section, tag, child)
          end
        end

        def append_prefatory_inline(section, tag, child)
          if tag == "termsource" && (child.origin || child.modification)
            append_ordered(section, :t, transform_term_sources([child]))
          elsif child.element_order&.any?
            t = prefatory_text(child)
            build_interleaved_content(t, child, child.element_order)
            append_ordered(section, :t, t)
          else
            append_prefatory_text(section, flatten_inline_text(child), child)
          end
        end

        def prefatory_text(node)
          t = Rfcxml::V3::Text.new
          t.anchor = to_ncname(anchor_for(node)) if anchor_for(node)
          t
        end

        def append_prefatory_text(section, text, node = nil)
          return if text.to_s.strip.empty?

          t = prefatory_text(node)
          t.content = [text]
          append_ordered(section, :t, t)
        end

        def append_prefatory_child(section, tag, child)
          return unless child

          attr = BlockTransformer::EXAMPLE_CHILD_ATTRS[tag]
          result = case tag
                   when "note" then transform_note(child, section)
                   when "example" then transform_example(child)
                   else example_child_transform(attr, child)
                   end
          to_array(result).each do |block|
            append_ordered(section, example_result_tag(block), block)
          end
        end

        # RFC artwork has no map overlay. Keep the figures and expose
        # each area's link immediately after them.
        def append_map(section, map)
          to_array(map.figure).each do |figure|
            append_prefatory_child(section, "figure", figure)
          end
          areas = model_attr(map, :area) || model_attr(map, :target)
          to_array(areas).each { |area| append_map_link(section, area) }
        end

        def append_map_link(section, area)
          link = if area.xref then build_xref(area.xref)
                 elsif area.link then build_link(area.link)
                 elsif area.eref then build_eref_xref(area.eref)
                 end
          return unless link

          t = Rfcxml::V3::Text.new
          append_ordered(t, area.link ? :eref : :xref, link)
          append_ordered(section, :t, t)
        end

        FORM_CHILDREN = {
          "text" => :text, "label" => :label, "input" => :input,
          "select" => :select, "textarea" => :textarea,
          "p" => :p, "table" => :table
        }.freeze

        # A static RFC can carry labels, values and choices, but has no
        # editable widgets or submission action.
        def append_form(section, form)
          each_mapped_child(form, FORM_CHILDREN) do |tag, child|
            if %w[p table].include?(tag)
              append_prefatory_child(section, tag, child)
            else
              text = inline_child_text(tag, child)
              append_prefatory_text(section, text, child)
            end
          end
        end

        PROVISION_CHILDREN = PROVISIONS.merge(
          "description" => :description, "component" => :component,
          "specification" => :specification, "verification" => :verification,
          "measurement-target" => :measurement_target, "import" => :import,
          "example" => :example, "subject" => :subject, "inherit" => :inherit
        ).freeze
        PROVISION_BLOCKS = {
          "p" => :p, "ul" => :ul, "ol" => :ol, "table" => :table,
          "figure" => :figure, "sourcecode" => :sourcecode,
          "note" => :note, "example" => :example, "formula" => :formula
        }.freeze

        def append_provision(section, tag, provision)
          title = flatten_inline_text(provision.title)
          label = [tag.capitalize, provision.identifier, title]
          append_prefatory_text(section, label.compact.join(" "), provision)
          each_mapped_child(provision, PROVISION_CHILDREN) do |kind, child|
            append_provision_part(section, kind, child)
          end
        end

        def append_provision_part(section, kind, child)
          case kind
          when *PROVISIONS.keys then append_provision(section, kind, child)
          when "subject", "inherit"
            append_prefatory_text(section, flatten_inline_text(child))
          when "example" then append_prefatory_child(section, kind, child)
          else
            each_mapped_child(child, PROVISION_BLOCKS) do |name, block|
              append_prefatory_child(section, name, block)
            end
          end
        end
      end
    end
  end
end
