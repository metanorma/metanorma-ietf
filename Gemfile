source "https://rubygems.org"
git_source(:github) { |repo| "https://github.com/#{repo}" }

gemspec

# The mxg stack: the metanorma gems this branch works with are carried as
# one PR per repository, cross-linked — the set is listed in
# metanorma/mxg (MXG-STACK.md). Nothing is released for it.
gem "metanorma", github: "metanorma/metanorma", branch: "feat/mxg-stack"

gem "canon"
# Spec/rake-only: the spec suite and the idnits3 Rakefile task read XML with
# Nokogiri; lib/ runs on Moxml.
gem "nokogiri"
gem "rake"
gem "rspec"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"
gem "simplecov"
gem "timecop"
gem "webmock"

eval_gemfile("Gemfile.devel") rescue nil
