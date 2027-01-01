require "simplecov"
SimpleCov.start do
  add_filter "/spec/"
end

require "bundler/setup"
require "asciidoctor"
require "metanorma-ietf"
# require "metanorma/standoc/converter"
require "rspec/matchers"
require "timecop"
require "canon/rspec_matchers"
require "htmlentities"
require "canon"

Canon::Config.instance.profile = :metanorma

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  # NOTE: we're working with timestamped documents. If we don't freeze time
  #   we'll have a bad time matching the headers.
  config.around(:example) do |example|
    # we won't use time=0, since we want to confirm meaningful time value
    Timecop.freeze Time.at(946702800).utc
    example.run
    Timecop.return
  end
end

OPTIONS = [{ backend: :ietf, header_footer: true }].freeze

def htmlencode(xml)
  HTMLEntities.new.encode(xml, :hexadecimal)
    .gsub("&#x3e;", ">").gsub("&#xa;", "\n")
    .gsub("&#x22;", '"').gsub("&#x3c;", "<").gsub("&#x26;", "&")
    .gsub("&#x27;", "'")
    .gsub(/\\u(....)/) do |_s|
    "&#x#{$1.downcase};"
  end
end

# WS3: the ported spec/isodoc surface. Runs Semantic-XML input through
# the full default pipeline (presentation stage included). The inputs
# are natively the unified semantic root (ns/standoc, flavor=ietf); no
# legacy-namespace translation runs at convert time.
def feature_convert(input)
  Metanorma::Ietf::Transformer.convert(input)
end

def strip_guid(xml)
  guid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
  xml.gsub(%r{ id="_[^"]+"}, ' id="_"')
    .gsub(%r{ from="_[^"]+"}, ' from="_"')
    .gsub(%r{ to="_[^"]+"}, ' to="_"')
    .gsub(%r{ target="_[^"]+"}, ' target="_"')
    .gsub(%r( anchor="_#{guid}"), ' anchor="_"')
    .gsub(%r( bibitemid="_#{guid}"), ' bibitemid="_"')
    .gsub(%r{<fetched>[^<]+</fetched>}, "<fetched/>")
    .gsub(%r{ schema-version="[^"]+"}, "")
end

def dtd_absolute_path
  Metanorma::Ietf::RFC2629DTD_URL
end

ASCIIDOC_BLANK_HDR = <<~HDR.freeze
  = Document title
  Author
  :docfile: test.adoc
  :nodoc:
  :novalid:
  :no-isobib:
  :data-uri-image: false

HDR

VALIDATING_BLANK_HDR = <<~HDR.freeze
  = Document title
  Author
  :docfile: test.adoc
  :nodoc:
  :data-uri-image: false

HDR

LOCAL_CACHED_ISOBIB_BLANK_HDR = <<~HDR.freeze
  = Document title
  Author
  :docfile: test.adoc
  :nodoc:
  :novalid:
  :local-cache: spec/relatondb

HDR


BLANK_HDR = <<~"HDR".freeze
         <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="semantic" version="#{Metanorma::Ietf::VERSION}" flavor="ietf">
         <bibdata type="standard">
          <title language="en" type="main">Document title</title>
           <contributor>
             <role type="publisher"/>
             <organization>
             <name>Internet Engineering Task Force</name>
         <abbreviation>IETF</abbreviation>
             </organization>
           </contributor>

           <language>en</language>
           <script>Latn</script>
  <status>
    <stage>published</stage>
  </status>

           <copyright>
             <from>2000</from>
             <owner>
               <organization>
             <name>Internet Engineering Task Force</name>
         <abbreviation>IETF</abbreviation>
               </organization>
             </owner>
           </copyright>
           <series type="stream">
             <title>IETF</title>
           </series>
           <ext>
    <doctype>internet-draft</doctype>
    <flavor>ietf</flavor>
    <ipr>trust200902</ipr>
    <pi>
    <tocinclude>yes</tocinclude>
  </pi>
  </ext>
         </bibdata>
                   <metanorma-extension>
     <semantic-metadata>
        <stage-published>true</stage-published>
     </semantic-metadata>
            <presentation-metadata>
              <toc-heading-levels>2</toc-heading-levels>
         <html-toc-heading-levels>2</html-toc-heading-levels>
         <doc-toc-heading-levels>2</doc-toc-heading-levels>
         <pdf-toc-heading-levels>2</pdf-toc-heading-levels>
            </presentation-metadata>
          </metanorma-extension>
HDR

# BLANK_HDR with the contributor the "Author" title line now produces
# (metanorma-ietf#360): the adoc-driven metanorma/ specs convert
# documents with that line, so their expected bibdata carries the
# author before the publisher
BLANK_HDR_AUTHOR = BLANK_HDR.sub(
  "<contributor>",
  "<contributor><role type=\"author\"/><person><name>" \
    "<forename>Author</forename>" \
    "<formatted-initials>A</formatted-initials></name></person>" \
    "</contributor>\n<contributor>",
).freeze

# WS3: the default pipeline's skeleton-document header, for ported
# spec/isodoc expectations (the old XML_HDR reflects the released
# path's skeleton defaults)
# The <?rfc?> PI block follows the transformer's PI_ORDER emission
# sequence (Transformer::MetadataTransformer::PI_ORDER): sortrefs,
# symrefs, tocdepth, subcompact, compact, strict. The previous order
# here was the reverse — the fingerprint of the old stack's reversed
# prolog-PI serialization (lutaml/canon#318).
FEATURE_HDR = <<~HDR.freeze
  <?rfc sortrefs="yes"?>
  <?rfc symrefs="yes"?>
  <?rfc tocdepth="4"?>
  <?rfc subcompact="no"?>
  <?rfc compact="yes"?>
  <?rfc strict="yes"?>
  <rfc category='std' ipr='trust200902' submissionType='IETF' version='3' xml:lang='en'>
    <front>
      <title/>
      <seriesInfo value='' name='Internet-Draft' asciiName='Internet-Draft'/>
      <date day="1" year="2000" month="January"/>
      <abstract anchor="_">
HDR

XML_HDR = <<~HDR.freeze
  <?rfc strict="yes"?>
  <?rfc compact="yes"?>
  <?rfc subcompact="no"?>
  <?rfc tocdepth="4"?>
  <?rfc symrefs="yes"?>
  <?rfc sortrefs="yes"?>
  <rfc xmlns:xi='http://www.w3.org/2001/XInclude' category='std' submissionType='IETF' version='3'>
    <front>
    <seriesInfo value='' name='RFC' asciiName='RFC'/>
      <abstract>
HDR

RFC_HDR = <<~HDR.freeze
  <?rfc strict="yes"?>
  <?rfc compact="yes"?>
  <?rfc subcompact="no"?>
  <?rfc tocdepth="4"?>
  <?rfc symrefs="yes"?>
  <?rfc sortrefs="yes"?>
         <rfc xmlns:xi='http://www.w3.org/2001/XInclude' category='std' submissionType='IETF' version='3'>
           <front>
    <seriesInfo value='' name='RFC' asciiName='RFC'/>
    <date day="1" year="2000" month="January"/>
  </front>
HDR

def mock_pdf
  allow(Mn2pdf).to receive(:convert) do |url, output, _c, _d|
    FileUtils.cp(url.gsub('"', ""), output.gsub('"', ""))
  end
end
