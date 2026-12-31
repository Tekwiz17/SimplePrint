cask "simpleprint" do
  version "0.5.1"
  sha256 "d561f0d45078ccb9022ec0adaa250da25972f23f15ad3d4bc0345d380ca5b97d"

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
