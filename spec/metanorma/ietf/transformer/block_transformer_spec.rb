# frozen_string_literal: true

require "spec_helper"
require "metanorma/ietf/transformer/ietf_to_rfc_v3"

RSpec.describe Metanorma::Ietf::Transformer::BlockTransformer do
  subject(:transformer) { Object.new.extend(described_class) }

  let(:blocks) { Metanorma::Document::Components::AncillaryBlocks }

  describe "#sourcecode_content" do
    it "escapes typed body text and preserves line breaks" do
      xml = '<sourcecode id="s"><body>x &lt; y<br/>z</body></sourcecode>'
      block = blocks::SourcecodeBlock.from_xml(xml)

      expect(transformer.sourcecode_content(block)).to eq("x &lt; y\nz")
    end

    it "keeps raw body content when the typed body class is absent" do
      hide_const("#{blocks}::SourcecodeBody")
      body = double(content: ["x &lt; y", "<br/>z"])
      block = double(content: [], body: body)

      expect(transformer.sourcecode_content(block)).to eq("x &lt; y<br/>z")
    end
  end
end
