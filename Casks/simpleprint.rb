cask "simpleprint" do
  version "0.6.2"
  sha256 "e86459971b4c2ad695264af3107e86da59198eb70867a59f3c387ea1a65954dc"

  url "https://github.com/Tekwiz17/SimplePrint/releases/download/v#{version}/SimplePrint.zip"
  name "SimplePrint"
  desc "Local print preview and document scanning with SimpleScan"
  homepage "https://github.com/Tekwiz17/SimplePrint"

  depends_on macos: ">= :sonoma"

  app "SimplePrint.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-cr", "#{appdir}/SimplePrint.app"],
                   sudo: false
  end

  caveats <<~EOS
    This ad-hoc signed app is not notarized. Installation clears extended
    attributes, including quarantine, on SimplePrint.app and its contents.
    Remove the virtual printer in SimplePrint Settings before uninstalling.
  EOS
end
