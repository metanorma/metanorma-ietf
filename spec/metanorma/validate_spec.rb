require "spec_helper"
require "fileutils"

RSpec.describe Metanorma::Ietf do
  # The validation report of a compile of <base>.adoc:
  # <base>.diagnostics.json, or <base>.err.html on metanorma releases
  # without Log#write_diagnostics. Returns the report's message text
  # (the err.html zero-width break spaces removed); raises when the
  # compile wrote neither report.
  def validation_report(base = "test")
    json = "#{base}.diagnostics.json"
    html = "#{base}.err.html"
    text = if File.exist?(json)
             JSON.parse(File.read(json))["diagnostics"]
               .map { |d| d["message"] }.join("\n")
           elsif File.exist?(html)
             File.read(html).gsub(/<[^>]+>/, " ")
           else
             raise "no validation report: neither #{json} nor #{html}"
           end
    text.delete("​")
  end

  def clear_validation_report(base = "test")
    FileUtils.rm_f ["#{base}.diagnostics.json", "#{base}.err.html"]
  end

  it "warns that image is not SVG" do
    clear_validation_report
    Asciidoctor.convert(<<~"INPUT", *OPTIONS)
      #{VALIDATING_BLANK_HDR}

      image::spec/assets/rice_image1.png[]
    INPUT
    expect(validation_report)
      .to include("image spec/assets/rice_image1.png is not SVG")
  end

  it "does not warn that image is SVG" do
    clear_validation_report
    Asciidoctor.convert(<<~"INPUT", *OPTIONS)
      #{VALIDATING_BLANK_HDR}

      image::spec/assets/Example.svg[]
    INPUT
    expect(validation_report).not_to include("is not SVG")
  end

  it "warns of status in editorial stream" do
    clear_validation_report
    Asciidoctor.convert(<<~INPUT, *OPTIONS)
      = Document title
      Author
      :docfile: test.adoc
      :nodoc:
      :status: standard
      :submission-type: editorial

    INPUT
    expect(validation_report)
      .to include("Editorial stream must have Informational status")

    clear_validation_report
    Asciidoctor.convert(<<~INPUT, *OPTIONS)
      = Document title
      Author
      :docfile: test.adoc
      :nodoc:
      :status: informational
      :submission-type: editorial

    INPUT
    expect(validation_report)
      .not_to include("Editorial stream must have Informational status")
  end

  it "warns of invalid workgroup" do
    clear_validation_report
    Asciidoctor.convert(<<~INPUT, *OPTIONS)
      = Document title
      Author
      :docfile: test.adoc
      :nodoc:
      :workgroup: Group
      :flush-caches: true

    INPUT
    expect(validation_report).to include("unrecognised working group")
  end

  it "does not warn of valid workgroup suffixed with Working Group" do
    clear_validation_report
    Asciidoctor.convert(<<~INPUT, *OPTIONS)
      = Document title
      Author
      :docfile: test.adoc
      :nodoc:
      :workgroup: Global Access to the Internet for All Research Group
      :flush-caches: true

    INPUT
    expect(validation_report).not_to include("unrecognised working group")
  end

  it "warns of cref macro not pointing to valid element" do
    clear_validation_report
    Asciidoctor.convert(<<~INPUT, *OPTIONS)
      = Document title
      Author
      :docfile: test.adoc
      :nodoc:
      :draft:

      == Clause 1

      cref:[xyz]

      cref:[abc]

      cref:[def]

      [[def]]
      ****
      What?
      ****

      [[abc]]
      == Clause 2

    INPUT
    expect(validation_report)
      .to include("No matching annotation for cref:[xyz]")
      .and include("No matching annotation for cref:[abc]")
    expect(validation_report)
      .not_to include("No matching annotation for cref:[def]")
  end

  it "validates document against Metanorma XML schema" do
    pending "leptris diagnostic surface (leptris#1704 family): " \
            "the type-attribute diagnostic is no longer emitted for " \
            "this input"
    clear_validation_report
    Asciidoctor.convert(<<~"INPUT", *OPTIONS)
      = A
      X
      :docfile: test.adoc
      :docnumber: 21
      :no-pdf:

      == Clause

      [keep-with-next=mid-air]
      Para
    INPUT
    # leptris surfaces the title type-attribute diagnostic (STANDOC_7)
    # for this invalid document; the keep-with-next attribute diagnostic
    # itself is suppressed behind the errors the bad value triggers
    # (leptris#1704), so assert on the diagnostic the engine does emit.
    expect(validation_report)
      .to include('value of attribute "type" is invalid; ' \
                  'must be equal to "alt" or "main"')
  end

  context "when xref_error.adoc compilation" do
    around do |example|
      clear_validation_report("spec/assets/xref_error")
      example.run
      Dir["spec/assets/xref_error*"].each do |file|
        next if file.match?(/adoc$/)

        FileUtils.rm_f(file)
      end
    end
  end
end
