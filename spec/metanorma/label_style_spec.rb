# frozen_string_literal: true

require "spec_helper"

require "kaleidl"

RSpec.describe "the IETF LADL label-style profile" do
  it "numbers formulas and examples, and labels notes outside " \
     "numbered sections" do
    path = File.expand_path("../../lib/metanorma/ietf/label_style.lml", __dir__)
    note = { "id" => "n1", "type" => "note", "children" => [] }
    formula = { "id" => "f1", "type" => "formula", "children" => [] }
    example = { "id" => "e1", "type" => "example", "children" => [] }
    tree = {
      "id" => "doc", "type" => "document", "context" => "DocumentContext",
      "children" => [
        { "id" => "fw", "type" => "preface", "context" => "ForewordContext",
          "children" => [note] },
        { "id" => "c1", "type" => "clause", "context" => "ClauseContext",
          "children" => [formula, example] },
      ]
    }
    labels = Kaleidl::Engine.new(Kaleidl.load_profile(path)).label(tree)
      .labels_by_element_id

    expect(%w[f1 e1 n1].map { |id| labels[id].sequence_value })
      .to eq(%w[1 1 1])
  end
end
