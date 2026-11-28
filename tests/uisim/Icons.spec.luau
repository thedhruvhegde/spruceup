--!strict
-- --uploaded-icons mode: the real Icon component takes its ImageLabel path and the renderer
-- draws the local PNG tinted with ImageColor3.
local Runner = require("../../tools/uisim/Runner")
local ClientStub = require("../../tools/uisim/ClientStub")
local Render = require("../../tools/uisim/render_html")

return function(T)
	T.describe("uisim uploaded-icons mode", function()
		T.it("patches every registry icon to an asset and renders it as a tinted PNG mask", function()
			local patch, map = Runner.uploadedIcons()
			local cs = ClientStub.new({ device = "phone_landscape", dataPatch = { ui = patch } })
			local Config = cs:module("ReplicatedStorage.Shared.Config")
			local icons = Config.get("ui").icons
			local id, entry = next(icons)
			T.expect(type(id)).toBe("string")
			T.expect(entry.assetId > 0).toBe(true)
			T.expect(map["rbxassetid://" .. entry.assetId] ~= nil).toBe(true)
			cs:boot()
			local L = cs:layout()
			local html = Render.page(L, { assetMap = map })
			T.expect(string.find(html, 'class="icon"', 1, true) ~= nil).toBe(true)
			T.expect(string.find(html, "data:image/png;base64,", 1, true) ~= nil).toBe(true)
		end)
	end)
end
