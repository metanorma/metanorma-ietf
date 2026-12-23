require "spec_helper"

RSpec.describe Metanorma::Ietf::Transformer::IetfToRfcV3 do
  let(:block_transformer) do
    File.expand_path(
      "../../../../lib/metanorma/ietf/transformer/block_transformer.rb",
      __dir__,
    )
  end

  # SourcecodeBody is type-only: it parses through its sourcecode parent
  def body(xml)
    Metanorma::Document::Components::AncillaryBlocks::SourcecodeBlock
      .from_xml(%(<sourcecode id="s">#{xml}</sourcecode>)).body
  end

  def body_text(xml)
    described_class.allocate.send(:sourcecode_body_text, body(xml))
  end

  it "loads without the typed-body inline classes" do
    %w[SemxElement LinkElement BrElement].each do |name|
      hide_const("Metanorma::Document::Components::Inline::#{name}")
    end
    expect { load block_transformer }.not_to raise_error
  end

  it "drops an original only when a semx renders it" do
    text = body_text(<<~XML.strip)
      <body>a <xref target="A" id="x1">orig</xref><semx element="xref" source="x1">rendered</semx> b</body>
    XML
    expect(text).to eq("a rendered b")
  end

  it "keeps an element without an id when a semx has no source" do
    text = body_text(<<~XML.strip)
      <body>a <semx element="autonum">1</semx> <xref target="A">kept</xref></body>
    XML
    expect(text).to eq("a 1 kept")
  end

  it "turns br into a newline" do
    expect(body_text("<body>x<br/>y</body>")).to eq("x\ny")
  end
end
