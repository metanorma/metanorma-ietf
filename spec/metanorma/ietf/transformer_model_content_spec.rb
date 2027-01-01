# frozen_string_literal: true

require "spec_helper"

RSpec.describe Metanorma::Ietf::Transformer do
  def render_sections(sections, presentation: false)
    input = "#{BLANK_HDR}<sections>#{sections}</sections></metanorma>"
    output = described_class.convert(input, presentation: presentation)
    Nokogiri::XML(output, &:strict).at_xpath("//middle")
  end

  section_types = %w[terms definitions]
  let(:containers) do
    {
      "paragraph" => "<p>%s</p>",
      "em" => "<p><em>%s</em></p>",
      "strong" => "<p><strong>%s</strong></p>",
      "tt" => "<p><tt>%s</tt></p>",
      "sub" => "<p><sub>%s</sub></p>",
      "sup" => "<p><sup>%s</sup></p>",
      "span" => '<p><span class="custom">%s</span></p>',
      "link" => '<p><link target="https://example.org">%s</link></p>',
      "xref" => '<p><xref target="paragraph">%s</xref></p>',
      "eref" => '<p><eref bibitemid="DOC">%s</eref></p>',
      "literal" => "<pre>%s</pre>",
      "listing" => "<sourcecode><body>%s</body></sourcecode>",
      "cell" => "<table><tbody><tr><td>%s</td></tr></tbody></table>",
      "item" => "<ul><li>%s</li></ul>",
    }
  end
  let(:parts) do
    %w[description specification measurement-target verification
       import component]
  end

  provision_types = %w[requirement recommendation permission]
  [true, false].each do |presentation|
    context "with presentation=#{presentation}" do
      let(:run) do
        <<~XML.strip
          <strong>left <identifier>ID</identifier> <callout target="a">3</callout> <ruby><ruby-pronunciation value="r"/>b</ruby> <label>Size</label> <input value="2"/> <textarea value="bytes"/> <select><option>A</option><option>B</option></select> <del>old</del><add>new</add> right</strong>
        XML
      end
      let(:words) { "left ID <3> b (r) Size 2 bytes A, B new right" }

      let(:xml) do
        render_sections(<<~XML, presentation: presentation)
          <clause id="body"><title>Body</title>
          <p>Use <tt><identifier>FID</identifier></tt> and <em>read <ruby><ruby-pronunciation value="reading"/>base</ruby></em>.</p>
          <pre>A<identifier>code</identifier><callout target="a">1</callout>B</pre>
          <sourcecode id="listing"><body>x<identifier>token</identifier><callout target="b">2</callout>y</body></sourcecode>
          </clause>
        XML
      end

      def normalized(node)
        node.text.gsub(/[[:space:]]+/, " ").strip
      end

      def nested_sections
        containers.map do |id, template|
          block = format(template, run)
          %(<clause id="#{id}"><title>T</title>#{block}</clause>)
        end.join
      end

      it "keeps the complete run once through nested inline containers" do
        result = render_sections(nested_sections, presentation: presentation)
        actual = result.xpath("./section").to_h do |section|
          [section["anchor"], normalized(section)]
        end
        expect(actual).to eq(containers.transform_values { "T #{words}" })
      end

      def listing
        <<~XML
          <clause id="c"><title>Code</title>
          <sourcecode><body>before <select><option>X</option><option>Y</option></select> <link target="https://example.org">#{run}</link> after</body></sourcecode>
          </clause>
        XML
      end

      def mixed_cells
        <<~XML
          <clause id="c"><title>Cells</title>
          <table><thead><tr>
            <th>Start <callout target="a">1</callout><p>Heading</p><callout target="b">2</callout> end</th>
          </tr></thead><tbody><tr>
            <td><p>Body</p>See <callout target="c">3</callout><ul><li>Item</li></ul><callout target="d">4</callout></td>
          </tr></tbody></table>
          </clause>
        XML
      end

      it "interleaves callouts and blocks in header and body cells" do
        result = render_sections(mixed_cells, presentation: presentation)
        cells = result.xpath(".//th | .//td").map { |c| normalized(c) }
        expect(cells).to eq(["Start <1> Heading <2> end",
                             "Body See <3> Item <4>"])
      end

      def listing_with_footnotes
        <<~XML
          <clause id="c"><title>Code</title>
          <sourcecode><body><strong>Start <identifier>ID</identifier> <fn reference="1"><p>First <em>note</em></p><p>Second paragraph</p></fn> end</strong></body></sourcecode>
          <sourcecode><body><span><em>Before <fn reference="2"><p>Another note</p></fn></em> <callout target="a">2</callout> after</span></body></sourcecode>
          </clause>
        XML
      end

      it "keeps footnote blocks beside new inlines in formatted listings" do
        result = render_sections(listing_with_footnotes,
                                 presentation: presentation)
        lines = result.xpath(".//sourcecode").map { |line| normalized(line) }
        expect(lines).to eq(["Start ID First note Second paragraph end",
                             "Before Another note <2> after"])
      end

      it "keeps listing choices and the authored text of rendered links" do
        result = render_sections(listing, presentation: presentation)
        expect(normalized(result.at_xpath(".//sourcecode")))
          .to eq("before X, Y #{words} after")
      end

      def terms_with_sources
        <<~XML
          <terms id="g"><title>#{run}</title><floating-title>#{run}</floating-title>
          <termsource status="modified"><origin bibitemid="DOC"/><modification><p>#{run}</p></modification></termsource>
          <term id="t1">
            <preferred><expression><name>First #{run}</name></expression></preferred>
            <admitted><expression><name>Also #{run}</name></expression></admitted>
            <deprecates><expression><name>Was #{run}</name></expression></deprecates>
            <definition><verbal-definition><p>Def</p></verbal-definition></definition>
            <termsource>From #{run}</termsource>
          </term></terms>
        XML
      end

      it "keeps titles, term names, sources and modifications in order" do
        result = render_sections(terms_with_sources, presentation: presentation)
        expect(normalized(result)).to eq(
          "#{words} #{words} [SOURCE: , modified — #{words}] First #{words} " \
          "Also #{words} DEPRECATED: Was #{words} Def [SOURCE: From #{words}]",
        )
      end

      def form_and_maps
        <<~XML
          <definitions id="g"><title>G</title>
          <form><label>Field #{run}</label><textarea value="Value"/></form>
          <imagemap><figure><image src="map.png"/></figure>
          <area><link target="https://example.org">Area #{run}</link></area></imagemap>
          <svgmap><figure><svg xmlns="http://www.w3.org/2000/svg"><circle r="3"/></svg></figure>
          <target href="key"><xref target="g">Key #{run}</xref></target></svgmap>
          </definitions>
        XML
      end

      it "keeps form labels and both kinds of map targets" do
        result = render_sections(form_and_maps, presentation: presentation)
        expect(normalized(result))
          .to eq("G Field #{words} Value Area #{words} Key #{words}")
      end

      def provision(kind)
        blocks = parts.map do |part|
          "<#{part}><p>#{part} #{run}</p></#{part}>"
        end
        <<~XML
          <terms id="g"><title>G</title><#{kind} model="default" id="r">
          <title>Title #{run}</title><identifier>/abc</identifier><subject>Users</subject>
          <classification><tag>Category</tag><value>For <link target="https://example.org">#{run}</link></value></classification>
          <inherit>From <xref target="g"/></inherit>
          #{blocks.join}<example><p>Eg #{run}</p></example>
          <permission model="default"><description><p>Nested #{run}</p></description></permission>
          </#{kind}></terms>
        XML
      end

      def prefatory_labels
        label = "See <em>this</em> now"
        <<~XML
          <terms id="g"><title>G</title>
          <floating-title><link target="https://example.org">#{label}</link></floating-title>
          <termsource><xref target="g">#{label}</xref></termsource>
          <imagemap><figure><image src="map.png"/></figure>
          <area><link target="https://example.org">#{label}</link></area></imagemap>
          <svgmap><figure><svg xmlns="http://www.w3.org/2000/svg"><path d="M1 1"/></svg></figure>
          <target href="key"><xref target="g">#{label}</xref></target></svgmap>
          <requirement model="default"><inherit>From <xref target="g">#{label}</xref>
          and <eref bibitemid="DOC">#{label}</eref></inherit></requirement>
          </terms>
        XML
      end

      it "keeps nested wording in prefatory references without identifiers" do
        result = render_sections(prefatory_labels, presentation: presentation)
        labels = result.xpath(".//xref | .//eref").map(&:text)
        expect(labels).to eq(Array.new(6, "See this now"))
      end

      def provision_text(kind)
        blocks = parts.map { |part| "#{part} #{words}" }.join(" ")
        "G #{kind.capitalize} /abc Title #{words} Users Category: " \
          "For #{words} From #{blocks} EXAMPLE Eg #{words} " \
          "Permission Nested #{words}"
      end

      provision_types.each do |kind|
        it "preserves all #{kind} parts and nested provisions" do
          result = render_sections(provision(kind), presentation: presentation)
          targets = result.xpath(".//xref/@target").map(&:value)
          expect([normalized(result), targets])
            .to eq([provision_text(kind), ["g"]])
        end
      end

      it "keeps inline identifiers and ruby readings exactly once" do
        expect(xml.at_xpath(".//t").text)
          .to eq("Use FID and read base (reading).")
      end

      it "keeps literal and sourcecode markers in place" do
        lines = xml.xpath(".//artwork | .//sourcecode").map(&:text)
        expect(lines).to eq(["Acode<1>B", "xtoken<2>y"])
      end

      it "uses nested link labels and reserves the URL for bare links" do
        labels = render_sections(link_paragraph, presentation: presentation)
          .xpath(".//tt | .//em | .//strong").map(&:text)
        expect(labels).to eq(["FID", "base (reading)", "https://example.org"])
      end

      it "keeps mixed content in preferred and admitted expression names" do
        term = render_sections(term_section, presentation: presentation)
          .at_xpath(".//section[@anchor='t1']")
        expect(term.xpath("./name | ./t").map(&:text))
          .to eq(["Foo I b (r)", "Adm I<1>", "Definition"])
      end

      def term_section
        <<~XML
          <terms id="g"><title>Glossary</title><term id="t1">
          <preferred><expression><name>Foo <identifier>I</identifier> <ruby><ruby-pronunciation value="r"/>b</ruby></name></expression></preferred>
          <admitted><expression><name>Adm <identifier>I</identifier><callout target="a">1</callout></name></expression></admitted>
          <definition><verbal-definition><p>Definition</p></verbal-definition></definition>
          </term></terms>
        XML
      end

      it "publishes only the inserted text for plain and marked-up edits" do
        paragraphs = render_sections(changes, presentation: presentation)
          .xpath(".//t").map(&:text)
        expect(paragraphs).to eq(Array.new(3, "Use SHA-256 now"))
      end

      def changes
        <<~XML
          <clause id="c"><title>Changes</title>
          <p>Use <del><identifier>SHA-1</identifier></del><add><identifier>SHA-256</identifier></add> now</p>
          <p>Use <del>SHA-1</del><add>SHA-256</add> now</p>
          <p>Use <tt><del><identifier>SHA-1</identifier></del><add><identifier>SHA-256</identifier></add></tt> now</p>
          <pre><del><identifier>SHA-1</identifier></del><add><identifier>SHA-256</identifier></add></pre>
          <sourcecode><body><del>SHA-1</del><add>SHA-256</add></body></sourcecode>
          </clause>
        XML
      end

      it "omits deletions from literal and sourcecode listings" do
        lines = render_sections(changes, presentation: presentation)
          .xpath(".//artwork | .//sourcecode").map(&:text)
        expect(lines).to eq(["SHA-256", "SHA-256"])
      end

      section_types.each do |section|
        context "with floating titles in #{section}" do
          let(:xml) do
            input = <<~XML
              #{BLANK_HDR_AUTHOR}<sections>
              <#{section} id="g"><title>Glossary</title>
                <p>a</p><floating-title id="ft" depth="2">FT</floating-title>
                <p>b</p><floating-title depth="2">Second</floating-title>
                <p type="floating-title" id="alone">Standalone</p>
              </#{section}></sections></metanorma>
            XML
            output = described_class.convert(input, presentation: presentation)
            Nokogiri::XML(output, &:strict)
          end

          it "emits each title once and keeps standalone paragraphs" do
            nodes = xml.xpath("//section[@anchor='g']/t")
            expect(nodes.map { |t| [t["anchor"], t.text] }).to eq(
              [[nil, "a"], ["ft", "FT"], [nil, "b"], [nil, "Second"],
               ["alone", "Standalone"]],
            )
          end

          it "produces valid RFC XML with unique anchors" do
            schema = File.open("lib/metanorma/ietf/schema/v3.rng") do |file|
              Nokogiri::XML::RelaxNG(file)
            end
            expect(schema.validate(xml)).to be_empty
          end
        end

        it "keeps marked-up provision titles in #{section}" do
          result = render_sections(provisions(section),
                                   presentation: presentation)
          path = ".//section[@anchor='g']/t[@anchor]"
          labels = result.xpath(path).map(&:text)
          expect(labels).to eq(provision_labels)
        end
      end

      def provisions(section)
        <<~XML
          <#{section} id="g"><title>Glossary</title>
          <requirement id="r" model="default">
            <title>Servers <strong>must</strong> use <em>strong</em> keys</title>
            <identifier>/a</identifier><description><p>D</p></description>
          </requirement>
          <recommendation id="rec" model="default">
            <title>Servers <em>should</em> rotate keys</title>
            <identifier>/b</identifier><description><p>E</p></description>
          </recommendation>
          <permission id="perm" model="default">
            <title>Servers <strong>may</strong> cache keys</title>
            <identifier>/c</identifier><description><p>F</p></description>
          </permission>
          </#{section}>
        XML
      end

      def provision_labels
        [
          "Requirement /a Servers must use strong keys",
          "Recommendation /b Servers should rotate keys",
          "Permission /c Servers may cache keys",
        ]
      end

      def link_paragraph
        <<~XML
          <clause id="links"><title>Links</title>
          <p><tt><link target="https://example.org"><identifier>FID</identifier></link></tt>
          <em>
            <link target="https://example.org"><ruby><ruby-pronunciation value="reading"/>base</ruby></link>
          </em>
          <strong><link target="https://example.org"/></strong></p>
          </clause>
        XML
      end
    end
  end

  context "with form values and readings in listings" do
    let(:xml) do
      render_sections(<<~XML)
        <clause id="body"><title>Body</title>
        <sourcecode><body><label>Size</label>: <input value="2"/> <textarea value="bytes"/> <ruby><ruby-annotation value="unit"/>B</ruby></body></sourcecode>
        <pre><label>Size</label>: <input value="2"/> <textarea value="bytes"/> <ruby><ruby-annotation value="unit"/>B</ruby></pre>
        </clause>
      XML
    end

    it "preserves the same text in both kinds of listing" do
      lines = xml.xpath(".//artwork | .//sourcecode").map(&:text)
      expect(lines).to eq(["Size: 2 bytes B (unit)"] * 2)
    end
  end

  context "with text nested in inline elements" do
    let(:xml) do
      render_sections(<<~XML)
        <clause id="body"><title>Body <identifier>A</identifier></title>
        <p><xref target="body">See <identifier>ID</identifier></xref>
          <link target="https://example.com"><ruby><rb>base</rb><rt>hint</rt></ruby></link>
          <sub><label>Field <identifier>name</identifier></label>: <input value="abc"/> <textarea value="xyz"/></sub></p>
        <table><tbody><tr><td>Cell <callout target="b">4</callout></td></tr></tbody></table>
        </clause>
      XML
    end

    it "carries titles and reference text" do
      labels = xml.xpath("./section/name | .//xref | .//eref").map(&:text)
      expect(labels).to eq(["Body A", "See ID", "base (hint)"])
    end

    it "keeps form labels and field values" do
      expect(xml.at_xpath(".//sub").text).to eq("Field name: abc xyz")
    end

    it "retains callouts in table cells" do
      expect(xml.at_xpath(".//td").text).to eq("Cell <4>")
    end
  end

  # ListItem declares these attributes but its 3.6.30 XML mapping only
  # populates a subset of the inline vocabulary. Exercise the typed input.
  context "with a mixed-content list item" do
    let(:item) do
      components = Metanorma::Document::Components
      node = components::Lists::ListItem.new
      order = described_class::OrderTracker
      order.track_text(node, "See ")
      id = components::Inline::IdentifierElement.new(text: ["Item"])
      marker = components::ReferenceElements::Callout.new(text: ["3"])
      ruby = components::TextElements::RubyElement.new(text: ["base"])
      order.append_ordered(node, :identifier, id)
      order.append_ordered(node, :callout, marker)
      order.append_ordered(node, :ruby, ruby)
      node
    end

    it "interleaves the item text, identifier, callout and ruby base" do
      transformer = described_class::IetfToRfcV3.new(nil)
      output = transformer.transform_list_item(item).to_xml
      expect(Nokogiri::XML(output).root.text).to eq("See Item<3>base")
    end

    context "with a nested list between inline runs" do
      let(:output) do
        components = Metanorma::Document::Components
        list = components::Lists::UnorderedList.from_xml(
          "<ul><li>nested</li></ul>",
        )
        item.unordered_lists = [list]
        order = described_class::OrderTracker
        order.track_element(item, :ul)
        order.track_text(item, "Then ")
        id = components::Inline::IdentifierElement.new(text: ["Next"])
        marker = components::ReferenceElements::Callout.new(text: ["4"])
        order.append_ordered(item, :identifier, id)
        order.append_ordered(item, :callout, marker)
        transformer = described_class::IetfToRfcV3.new(nil)
        transformer.transform_list_item(item).to_xml
      end

      it "wraps each inline run in a paragraph in source order" do
        expect(output).to be_xml_equivalent_to(
          "<li><t>See Item&lt;3&gt;base</t><ul><li>nested</li></ul>" \
          "<t>Then Next&lt;4&gt;</t></li>",
        )
      end
    end
  end

  section_types.each do |tag|
    context "with prefatory blocks in #{tag}" do
      let(:section) do
        xml = render_sections(<<~XML)
          <#{tag} id="glossary"><title>Glossary</title>
          <floating-title>Key <identifier>terms</identifier></floating-title>
          <toc><ul><li><p>Contents entry</p></li></ul></toc>
          <form><label>Choose <identifier>one</identifier></label>
          <select><option>First</option><option>Second</option></select>
          <textarea value="Comments"/></form>
          <imagemap><figure><image src="map.png"/></figure>
          <area><link target="https://example.com">Map key</link></area></imagemap>
          <svgmap><figure><svg xmlns="http://www.w3.org/2000/svg"><path d="M1 2"/></svg></figure></svgmap>
          <termsource>From <identifier>ABC</identifier></termsource>
          <termsource><origin bibitemid="DOC"/></termsource>
          <requirement id="req" model="default"><identifier>/req</identifier>
            <description><p>Required <em>action</em></p></description></requirement>
          <recommendation model="default"><description><p>Recommended action</p></description></recommendation>
          <permission model="default"><description><p>Permitted action</p></description></permission>
          </#{tag}>
        XML
        xml.at_xpath("./section[@anchor='glossary']")
      end

      it "preserves authored text and lists in source order" do
        content = section.xpath("./t | ./ul").map { |node| node.text.strip }
        expect(content).to eq(expected_content)
      end

      it "retains mapped artwork and links" do
        paths = "./figure/artwork/@src | ./t/eref/@target | ./t/xref/@target"
        expect(section.xpath(paths).map(&:value))
          .to eq(["map.png", "https://example.com", "DOC"])
      end

      it "keeps the SVG from the SVG map" do
        path = "./figure/artwork[@type='svg']/*"
        expect(section.at_xpath(path).name).to eq("svg")
      end

      it "anchors the provision label" do
        expect(section.at_xpath("./t[@anchor='req']").text)
          .to eq("Requirement /req")
      end
    end
  end

  def expected_content
    [
      "Key terms", "Contents entry", "Choose one", "First, Second", "Comments",
      "Map key", "From ABC", "[SOURCE: ]", "Requirement /req",
      "Required action", "Recommendation", "Recommended action",
      "Permission", "Permitted action"
    ]
  end
end
