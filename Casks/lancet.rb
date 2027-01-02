cask "lancet" do
  version "0.2.0"
  sha256 "2c9b644065cc5be0ecc9afa8ce90ad3bc6553938e9644603bee851e2f1064f63"

  url "https://github.com/neddes/lancet/releases/download/v#{version}/Lancet-v#{version}-macos-arm64.zip"
  name "Lancet"
  desc "Fast native macOS screenshot, mockup studio, annotation & CLI engine built in pure Blood"
  homepage "https://lancet.dev"

  depends_on macos: ">= :sequoia"
  depends_on arch: :arm64

  app "Lancet.app"
  binary "#{appdir}/Lancet.app/Contents/MacOS/lancet"

  zap trash: [
    "~/.config/lancet",
  ]
end
