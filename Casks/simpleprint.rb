cask "simpleprint" do
  version "0.4.16"
  sha256 "121c86ba299b3934cd095ebd0edf33e986602548e5da6142cbb3315cecbde864"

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
