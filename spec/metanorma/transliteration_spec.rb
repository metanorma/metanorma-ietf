# frozen_string_literal: true

require "spec_helper"

RSpec.describe Metanorma::Ietf::Transformer::Transliteration do
  it "transliterates accented Latin names and titles to ASCII" do
    expect(described_class.transliterate("Ölaf Nürk")).to eq "Olaf Nurk"
    expect(described_class.transliterate("Dócument title"))
      .to eq "Document title"
    expect(described_class.transliterate("Sláte Rock and Gravel Company"))
      .to eq "Slate Rock and Gravel Company"
  end

  it "handles non-decomposing Latin letters and typographic punctuation" do
    expect(described_class.transliterate("Łódź Straße Æsir"))
      .to eq "Lodz Strasse AEsir"
    expect(described_class.transliterate("“quote” — …"))
      .to eq '"quote" -- ...'
  end

  it "always returns ASCII for non-ASCII input" do
    expect(described_class.transliterate("Москва")).to be_ascii_only
  end
end
