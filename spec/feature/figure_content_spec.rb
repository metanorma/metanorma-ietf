require "spec_helper"

# Fix-wave specs for metanorma-ietf#296 (figure/image gaps) and #305
# (image sizing). 0.2.9 parse ghosts are documented as pending specs
# (metanorma-document#46 family).
RSpec.describe "IETF figure and image content (#296, #305)" do
  PNG = "data:image/png;base64," \
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQD" \
        "wAEhQGAhKmMIQAAAABJRU5ErkJggg==".freeze

  [true, false].each do |presentation|
    it "keeps both SVG drawings with presentation=#{presentation}" do
      input = <<~XML
        #{BLANK_HDR}
        <sections><clause id="body"><title>Body</title>
        <figure id="direct"><p>Before</p>
          <svg xmlns="http://www.w3.org/2000/svg"><circle r="10"/></svg>
          <p>After</p></figure>
        <figure id="parent"><figure id="sub"><name>Detail</name>
          <svg xmlns="http://www.w3.org/2000/svg"><path d="M0 1"/></svg>
        </figure></figure>
        </clause></sections></metanorma>
      XML
      transformer = Metanorma::Ietf::Transformer
      out = transformer.convert(input, presentation: presentation)
      xml = Nokogiri::XML(out, &:strict)
      ns = { "s" => "http://www.w3.org/2000/svg" }
      expect(xml.xpath("//artwork").size).to eq(2)
      direct = xml.at_xpath("//figure[@anchor='direct']")
      expect(direct.at_xpath("preamble").text).to eq("Before")
      circle = direct.at_xpath("artwork[@type='svg']/s:svg/s:circle", ns)
      expect(circle["r"]).to eq("10")
      expect(direct.at_xpath("postamble").text).to eq("After")
      parent = xml.at_xpath("//figure[@anchor='parent']")
      sub = parent.at_xpath("artwork[@anchor='sub'][@type='svg']")
      expect(sub["name"]).to eq("Detail")
      expect(sub.at_xpath("s:svg/s:path", ns)["d"]).to eq("M0 1")
    end
  end

  it "does not repeat the first drawing for a second direct SVG" do
    input = <<~XML
      #{BLANK_HDR}
      <sections><clause id="body"><title>Body</title>
      <figure id="f"><name>Cap</name>
        <svg xmlns="http://www.w3.org/2000/svg"><circle r="1"/></svg>
        <svg xmlns="http://www.w3.org/2000/svg"><circle r="2"/></svg>
      </figure>
      </clause></sections></metanorma>
    XML
    out = Metanorma::Ietf::Transformer.convert(input, presentation: false)
    xml = Nokogiri::XML(out, &:strict)
    ns = { "s" => "http://www.w3.org/2000/svg" }
    circles = xml.xpath("//figure[@anchor='f']/artwork/s:svg/s:circle", ns)
    expect(circles.map { |circle| circle["r"] }.count("1")).to eq(1)
  end

  it "folds subfigure content into the parent figure" do
    # was pending: subfigure fold inputs were parse-ghosted (#296/#303);
    # FigureBlock maps the subfigures now
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <figure id="f0"><name>Parent</name>
      <figure id="f1"><name>First sub</name><image id="i1" src="#{PNG}" mimetype="image/png"/></figure>
      <figure id="f2"><name>Second sub</name><image id="i2" src="#{PNG}" mimetype="image/png"/></figure>
      </figure>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(
      /#{'<artwork[^>]* anchor="i1"[^>]* name="First sub"|' \
        '<artwork[^>]* name="First sub"[^>]* anchor="i1"'}/,
    )
    expect(out).to match(/name="Second sub"/)
    expect(out).to match(/<name>Parent<\/name>/)
  end

  it "carries the figure key definition list" do
    # was pending: the key dl did not survive ingest (#296); the walk
    # folds it into the postamble now
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <figure id="f1"><name>Keyed</name>
      <image id="i1" src="#{PNG}" mimetype="image/png"/>
      <dl id="k1" key="true"><dt>A</dt><dd><p id="kd1">alpha line</p></dd></dl>
      </figure>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to include("A: alpha line")
  end

  it "carries image sizing to artwork and leaves unsized images alone" do
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <figure id="f1"><image id="i1" src="#{PNG}" mimetype="image/png" width="300" height="200"/></figure>
      <figure id="f2"><image id="i2" src="#{PNG}" mimetype="image/png"/></figure>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(
      /<artwork[^>]*anchor="i1"[^>]*width="300"[^>]*height="200"/,
    )
    expect(out).not_to match(/<artwork[^>]*anchor="i2"[^>]*width=/)
  end

  it "recovers an inline image in a plain paragraph as an anchored figure" do
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <p id="p1">Before <image id="i1" src="#{PNG}" mimetype="image/png"/> after.</p>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(%r{<figure>\s*<artwork anchor="i1"})
    expect(out).not_to include("[IMAGE")
  end

  it "recovers an inline image inside a list item" do
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <ul id="u1"><li><p id="lp1">Item <image id="i2" src="#{PNG}" mimetype="image/png"/> tail.</p></li></ul>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(/<artwork anchor="i2"/)
    expect(out).not_to include("[IMAGE")
  end

  it "carries the figure [SOURCE:] attribution" do
    # was pending: FigureBlock mapped the source ATTRIBUTE only (#296);
    # the citation elements map as of metanorma-document 0.5.13 and
    # render through the shared term-source bracket
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <figure id="f1"><image id="i1" src="#{PNG}" mimetype="image/png"/>
      <source status="generalisation"><origin bibitemid="ISO712" type="inline" citeas="ISO 712"/></source>
      </figure>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(%r{\[SOURCE: <xref target="ISO712"/>\]})
  end

  it "carries sourcecode src" do
    # was pending: SourcecodeBlock mapped no src attribute (#296);
    # the mapping ships in metanorma-document 0.5.13
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <sourcecode id="s1" src="https://example.com/code.rb"/>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(/<sourcecode[^>]* src="https:\/\/example\.com\/code\.rb"/)
  end

  it "carries intra-figure explanatory paragraphs" do
    # was pending: FigureBlock mapped no p (#296/#303 ledger); the
    # fold carries pre-artwork paragraphs into the preamble and
    # post-artwork ones into the postamble now
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <figure id="f1"><p id="fp1">PREAMBLETEXT</p>
      <image id="i1" src="#{PNG}" mimetype="image/png"/>
      <p id="fp2">POSTAMBLETEXT</p></figure>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to include("PREAMBLETEXT")
    expect(out).to include("POSTAMBLETEXT")
  end

  it "renders a clause-level pre as ascii-art artwork" do
    # was pending: sections mapped no pre (#296); the literal_blocks
    # mapping ships in metanorma-standoc and the transformer renders
    # the block as ascii-art artwork
    input = <<~INPUT
      #{BLANK_HDR}
      <sections><clause id="c1"><title>Body</title>
      <pre id="pre1">ASCII ART HERE</pre>
      </clause></sections>
      </metanorma>
    INPUT
    out = strip_guid(feature_convert(input))
    expect(out).to match(/<artwork[^>]*type="ascii-art"[^>]*>.*ASCII ART HERE/m)
  end
end
