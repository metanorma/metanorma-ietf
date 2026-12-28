# frozen_string_literal: true

module Metanorma
  module Ietf
    module Transformer
      module RfcV3ToIetf
        # Transforms RFC XML v3 <front> content into Metanorma bibdata
        # contributors and preface sections.
        module FrontTransformer

          def transform_abstract(abstract_node)
            return nil unless abstract_node

            section = Metanorma::IetfDocument::Sections::IetfContentSection.new(
              id: "_abstract",
            )

            to_array(abstract_node.t).each do |t_node|
              p = transform_t(t_node)
              OrderTracker.append_ordered(section, :paragraphs, p) if p
            end

            to_array(abstract_node.dl).each do |dl_node|
              dl = transform_dl(dl_node)
              OrderTracker.append_ordered(section, :definition_lists, dl) if dl
            end

            section
          end

          def transform_front_note(note_node)
            return nil unless note_node

            clause = Metanorma::IetfDocument::Sections::IetfContentSection.new(
              id: resolve_id(note_node),
            )

            title = extract_node_title(note_node)
            clause.title = build_title_element(title) if title && !title.empty?

            note = Metanorma::Document::Components::Blocks::NoteBlock.new
            to_array(note_node.t).each do |t_node|
              p = transform_t(t_node)
              note.content = to_array(note.content)
              note.content << p if p
            end

            empty_note = note.content.nil? ||
              (note.content.is_a?(Array) && note.content.empty?)
            clause.notes = [note] unless empty_note

            clause
          end

          def build_contributors_from_front(front)
            contributors = []
            return contributors unless front

            to_array(front.author).each do |author_node|
              contributor = build_author_contributor(author_node)
              contributors << contributor if contributor
            end

            contributors
          end

          def build_author_contributor(author_node)
            role_type = author_node.role == "editor" ? "editor" : "author"
            role = ::Relaton::Bib::Contributor::Role.new(type: role_type)

            person = build_relaton_person(author_node)
            org = nil

            if author_node.organization
              org = build_relaton_organization(author_node.organization)
            end

            # Add postal address
            if author_node.address && author_node.address.postal
              postal_lines = to_array(author_node.address.postal.postal_line)
              formatted = postal_lines.map do |pl|
                extract_rfc_text(pl)
              end.select { |t| !t.empty? }
              if formatted.any?
                org ||= ::Relaton::Bib::Organization.new
                addr = ::Relaton::Bib::Address.new(
                  formatted_address: formatted.join("\n"),
                )
                org.address = [addr]
              end
            end

            contributor = ::Relaton::Bib::Contributor.new(role: [role])
            contributor.person = person if person

            if person && org
              affiliation = ::Relaton::Bib::Affiliation
                .new(organization: org)
              person.affiliation = [affiliation]
            elsif org && !person
              contributor.organization = org
            end

            contributor
          end

          def build_relaton_person(author_node)
            fullname = author_node.fullname
            surname = author_node.surname
            initials = author_node.initials

            return nil if !fullname && !surname

            person = ::Relaton::Bib::Person.new
            name = ::Relaton::Bib::FullName.new

            if fullname && !fullname.to_s.empty?
              name.completename = ::Relaton::Bib::LocalizedString.new(
                content: fullname.to_s,
              )
            end
            if surname && !surname.to_s.empty?
              name.surname = ::Relaton::Bib::LocalizedString.new(
                content: surname.to_s,
              )
            end
            if initials && !initials.to_s.empty?
              name.formatted_initials = ::Relaton::Bib::LocalizedString.new(
                content: initials.to_s,
              )
            end

            person.name = name

            # Add contact info from address
            if author_node.address
              address = author_node.address
              if address.email
                to_array(address.email).each do |email_node|
                  text = extract_rfc_text(email_node)
                  next if text.nil? || text.empty?

                  person.email = to_array(person.email)
                  person.email << text
                end
              end

              if address.uri
                text = extract_rfc_text(address.uri)
                if text && !text.empty?
                  person.uri = [::Relaton::Bib::Uri.new(content: text)]
                end
              end
            end

            person
          end

          def build_relaton_organization(rfc_org)
            org = ::Relaton::Bib::Organization.new
            name_text = extract_rfc_text(rfc_org)
            if name_text && !name_text.empty?
              org.name = [::Relaton::Bib::TypedLocalizedString.new(
                content: name_text,
              )]
            end
            if rfc_org.abbrev && !rfc_org.abbrev.to_s.empty?
              org.abbreviation = ::Relaton::Bib::LocalizedString.new(
                content: rfc_org.abbrev.to_s,
              )
            end
            org
          end

          def build_person(author_node)
            fullname = author_node.fullname
            surname = author_node.surname
            initials = author_node.initials

            return nil if !fullname && !surname

            person = Metanorma::Document::Relaton::Person.new
            name = Metanorma::Document::Relaton::FullName.new

            if fullname && !fullname.to_s.empty?
              name.completename = build_localized_string(fullname)
            end
            if surname && !surname.to_s.empty?
              name.surname = build_localized_string(surname)
            end
            if initials && !initials.to_s.empty?
              name.initials = [build_localized_string(initials)]
            end

            person.name = name

            # Add contact info from address
            if author_node.address
              address = author_node.address
              if address.email
                to_array(address.email).each do |email_node|
                  text = extract_rfc_text(email_node)
                  person.email = to_array(person.email)
                  person.email << text if text && !text.empty?
                end
              end

              if address.uri
                text = extract_rfc_text(address.uri)
                if text && !text.empty?
                  person.uri = Metanorma::Document::Relaton::TypedUri
                    .new(content: text)
                end
              end
            end

            person
          end
        end
      end
    end
  end
end
