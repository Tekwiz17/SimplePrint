cask "simpleprint" do
  version "0.4.19"
  sha256 "c2159aaeae74d6fc285366182546e8c9485743a0e1a1499cfbab766fdd94e75e"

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
