local module = {}
local MarketPlaceService = game:GetService("MarketplaceService")
local AnalyticsService = game:GetService("AnalyticsService")
local DatastoreService = game:GetService("DataStoreService")
local HTTPService = game:GetService("HttpService")
local ServerStorage = game:GetService("ServerStorage")
local Rep = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local ProductStore = DatastoreService:GetDataStore("Production-ProductOwnership")
local PurchasedGiftsStore = DatastoreService:GetDataStore("PruchasedGifts")

local DataManager = require(ServerStorage.DataManager)
local MessagingService = require(ServerStorage.GlobalMessagingServer)
local DevProductCallbacks = require(script.DevProductCallbacks)
local ProductInfo = require(Rep.Modules.ProductService.ProductInfo)

local Cache = {}
local PendingGamepassGiftRequests = {}
local PendingDevProductGiftRequests = {}
local WaitingGiftBeacons = {}

local DataTemplate = {
	Pending = {},
	Ownership = {}
}

 -- SETTINGS --
local MaxGiftBeaconWaitTime = 5
local LogGiftMessage = true


local function RunDeveloperProductCallback(Player: Player, DevProductId: number, IsAGift: boolean)
	--print("running dev product callback for product id", DevProductId)
	if not ProductInfo.DeveloperProducts[DevProductId] then
		warn("[ProductSystemServer] RunDeveloperProductCallback: No entry for dev product", DevProductId)
		return false
	end
	
	local Callback = DevProductCallbacks[DevProductId]
	if not Callback then
		warn("[ProductSystemServer] RunDeveloperProductCallback: No callback for dev product",  DevProductId, "what the freak")
		return false
	end
	
	local Success, Error = pcall(function()
		Callback(Player, DevProductId, IsAGift)
	end)
	
	if Success then
		print("Ran developerproduct callback successfully")
		return true
	else
		warn("[ProductSystemServer] RunDeveloperProductCallback: Callback for dev product id", DevProductId .. "failed :", Error)
		return false
	end
end


function GetOwnershipStoreAsync(UserId)
	local OwnershipStore
	
	local Success, Error = pcall(function()
		OwnershipStore = ProductStore:GetAsync(tostring(UserId))
		
		if OwnershipStore == nil then
			--print("First join, setting data -", UserId)
			
			OwnershipStore = DataTemplate
			task.defer(function()
				SetOwnershipStoreAsync(UserId, DataTemplate)
		    end)
		end
		
		
		if Players:GetPlayerByUserId(UserId) then
			Cache[UserId] = OwnershipStore
		end
	end)
	
	if Success then
		return OwnershipStore
	else
		warn("[ProductSystemServer] GetOwnershipStoreAsync: Error getting data for", UserId, "Error:", Error)
	end
end

function UpdateOwnershipStoreAsync(UserId, Callback)
	local Success, Error = pcall(function()
		local ReturnValue = ProductStore:UpdateAsync(tostring(UserId), function(Current, DatastoreOptions)
			if Current == nil then
				Current = DataTemplate
			end
			
			return Callback(Current, DatastoreOptions)
		end)

		--if Players:GetPlayerByUserId(UserId) then
			--Cache[UserId] = New
		--end
	end)
end

function SetOwnershipStoreAsync(UserId, Data)
	local Success, Error = pcall(function()
		ProductStore:SetAsync(tostring(UserId), Data, {UserId})

		if Players:GetPlayerByUserId(UserId) then
			Cache[UserId] = Data
		end
	end)
end

function CheckForPendingGifts(Player)
	local PendingGifts = {}
	
	local Data = GetOwnershipStoreAsync(Player.UserId)

	if #Data.Pending > 0 then -- Player has pending gifts
		PendingGifts = Data.Pending
			
		-- Clear pending gifts
		UpdateOwnershipStoreAsync(Player.UserId, function(current)
			current.Pending = {}
			return current
		end)
		Cache[Player.UserId].Pending = {}
	end

	return PendingGifts, Data
end

function LogPurchase(Player: Player, RobuxSpent: number, PurchaseData: {})
	local Replica = DataManager:GetReplica(Player)
	if not Replica then
		warn("[ProductSystemServer] LogPurchase: No replica for player", Player.Name)
		return
	end
	
	Replica:SetValue({"Robux", "RobuxSpent"}, Replica.Data.Robux.RobuxSpent + RobuxSpent)
	Replica:ArrayInsert({"Robux", "Purchases"}, PurchaseData)
	
	--print(PurchaseData)
	if PurchaseData.IsGift then
		--print("is gift")

		task.defer(function()
			PurchasedGiftsStore:SetAsync(tostring(Player.UserId) .. "_" .. tostring(PurchaseData.Timestamp), PurchaseData, {Player.UserId})
			warn("Saved copy of gift to datastore")
		end)
	end
	
	task.defer(function()
		AnalyticsService:LogCustomEvent(Player, "RobuxPurchase", RobuxSpent)

		if PurchaseData.IsGift then
			AnalyticsService:LogCustomEvent(Player, "GiftSent", 1)
		end
	end)
end


function WaitForReturnBeacon(OriginalInfoPacket: {})
	local function AddGiftToPendingDatastore(InfoPacket)
		print("No beacon returned. Adding gift to players pending gifts.")
		
		WaitingGiftBeacons[OriginalInfoPacket.gift_id] = nil
		
		UpdateOwnershipStoreAsync(OriginalInfoPacket.targetplayer_id, function(current)
			table.insert(current.Pending, OriginalInfoPacket)
			return current
		end)
	end
	
	WaitingGiftBeacons[OriginalInfoPacket.gift_id] = task.delay(MaxGiftBeaconWaitTime, AddGiftToPendingDatastore)
	print(OriginalInfoPacket, "waiting for return beacon...")
end

function SendGiftBeacon(InfoPacket)
	local TargetPlayer = Players:GetPlayerByUserId(InfoPacket.targetplayer_id)
	if not TargetPlayer then
		WaitForReturnBeacon(InfoPacket)
		MessagingService:SendInfoPacket(InfoPacket)
		return
	end
	
	print("[ProductServiceServer] Gift target is in server, not sending beacon.", InfoPacket)
	
	-- Award thing
	-- Player will get notified via RecievedGift event later in the code (6 lines down)
	if InfoPacket.product_type == "developer_product" then
		RunDeveloperProductCallback(TargetPlayer, ProductInfo.DeveloperProducts[InfoPacket.product_id].GiftParent, true)
	end

	Rep.Events.ProductService.RecievedGift:FireClient(TargetPlayer, InfoPacket)
	print("Awarded thing successfully")
end

function UpdateOwnsGamepassDatastore(UserId: number, ProductId: number, Owns: boolean, IsGift: boolean)
	local DatastoreSuccess, DatastoreError = pcall(function()
		UpdateOwnershipStoreAsync(UserId, function(current)
			if current == nil then
				current = {
					Pending = {},
					Ownership = {},
				}
			end
			if type(current.Ownership) ~= "table" then
				current.Ownership = {}
			end
			
			ProductId = tostring(ProductId)
			if Owns == true then
				-- Insert product into the data
				current.Ownership[ProductId] = true
			else
				-- Remove the product from the data
				current.Ownership[ProductId] = nil
			end
		
			local PlayerInServer = Players:GetPlayerByUserId(UserId)
			if PlayerInServer then
				Cache[UserId] = current
				Rep.Events.ProductService.OwnershipTableUpdate:FireClient(PlayerInServer, Cache[UserId])
			end
			
			return current
		end)
	end)
	
	if DatastoreSuccess == true then
		print("UpdateOwnsGamepassDatastore return true")
		return true
	else
		print("UpdateOwnsGamepassDatastore return false", DatastoreError)
		return false, DatastoreError
	end
end

local function CheckDatastoreOwnership(UserId: number, ProductId: number)
	local Data = GetOwnershipStoreAsync(UserId)

	return Data.Ownership[tostring(ProductId)] == true
end

local function CheckUniversalOwnership(UserId: number, ProductId: number)
	local OwnsProduct = false
	
	local MarketPlaceStatus
	local Success, Error = pcall(function()
		MarketPlaceStatus = MarketPlaceService:UserOwnsGamePassAsync(UserId, ProductId)
	end)
	
	if Success then
		if MarketPlaceStatus == true then
			OwnsProduct = true
			return OwnsProduct
		end
	else
		warn("[ProductSystemServer] CheckUniversalOwnership:", Error)
		return false
	end
	
	if CheckDatastoreOwnership(UserId, ProductId) == true then
		OwnsProduct = true
		return true
	else
		return false
	end
end

function module:OwnsProduct(Player: Player | number, ProductId: number)
	
	local UserId

	if type(Player) == "userdata" then
		UserId = Player.UserId
	elseif type(Player) == "number" then
		UserId = Player
	end

	local PlayerInServer = Players:GetPlayerByUserId(UserId)
	
	if PlayerInServer then
		if not Cache[UserId] then
			return CheckUniversalOwnership(UserId, ProductId)
		end
		
		if Cache[UserId].Ownership[ProductId] ~= nil then
			return Cache[UserId].Ownership[ProductId]
		else
			local Owns = CheckUniversalOwnership(UserId, ProductId)
			
			Cache[UserId].Ownership[ProductId] = Owns
			
			Rep.Events.ProductService.OwnershipTableUpdate:FireClient(PlayerInServer, Cache[UserId])
			return Owns
		end
	else
		return CheckUniversalOwnership(UserId, ProductId)
	end
end

function module.HandleGamepassPurchase(Player: Player, GamepassId: number, WasPurchased: boolean)
	if WasPurchased == true then
		print("Purchase successful")
		local Replica = DataManager:GetReplica(Player)
		local GamepassInfo = MarketPlaceService:GetProductInfo(GamepassId, Enum.InfoType.GamePass)
		print("[ProductSystemServer] Gamepass was purchased by", Player.Name .. ":", GamepassInfo)

        UpdateOwnsGamepassDatastore(Player.UserId, GamepassId, true, false)
		LogPurchase(Player, GamepassInfo.PriceInRobux, {
			Type = "Gamepass",

			ProductId = GamepassId,
			RobuxSpent = GamepassInfo.PriceInRobux,
			Timestamp = os.time(),
			IsGift = false,
		})

		-- Update cache (already done in UpdateOwnsGamepassDatastore)
		--Cache[Player.UserId].Ownership[GamepassId] = true
		
		Rep.Events.ProductService.SuccessfulPurchase:FireClient(Player, GamepassId, false)
	else
		print("Purchase cancelled")
	end
end



function module.ProcessDevProductReciept(RecieptInfo)
	local Player = Players:GetPlayerByUserId(RecieptInfo.PlayerId)
	if not Player then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- wait until player rejoins
	end
	
	local ProductEntry = ProductInfo.DeveloperProducts[RecieptInfo.ProductId]
	if not ProductEntry then warn("[ProductSystemServer] No data for developer with product id", RecieptInfo.ProductId) return end
	
	local Details
	
	if ProductEntry.IsGiftProduct and ProductEntry.IsGamepassGift then -- Developer product that was purchased is a gifted gamepass
		print("Started dev product gamepass gift logic")
		
		local GiftDetails = PendingGamepassGiftRequests[Player.UserId]
		if not GiftDetails then
			warn("[ProductSystemServer] ProcessDevProductReciept: Method called on developer product that IsGamepassGift but no entry from player is present in PendingGamepassGiftRequests.")
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		Details = GiftDetails
		
		-- Try to give target player the gamepass
		local Successful, Error = UpdateOwnsGamepassDatastore(GiftDetails.GiftingToId, GiftDetails.GamepassId, true, true)
		if Successful == false then
			warn("[ProductSystemServer] ProcessDevProductReciept: UpdateOwnsGamepassDatastore(gift) failed:", Error)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		
		local GiftInfoPacket = {
			type = "gift_beacon",
			product_id = GiftDetails.GamepassId,
			product_type = "gamepass",
			targetplayer_id = GiftDetails.GiftingToId,
			from_id = RecieptInfo.PlayerId,
			server_id = game.JobId or game.PrivateServerId,
			message = GiftDetails.Message,
			
			gift_id = HTTPService:GenerateGUID(),
		}
		
		SendGiftBeacon(GiftInfoPacket)
		
		print("[ProductServiceServer] Gift sent:", GiftInfoPacket)
		Rep.Events.ProductService.SuccessfulPurchase:FireClient(Player, RecieptInfo.ProductId, true, GiftDetails)
	elseif ProductEntry.IsGiftProduct and not ProductEntry.IsGamepassGift then -- Developer product that was purchased is a gifted developer product
		print("Started dev product gift logic")
		
		local GiftDetails = PendingDevProductGiftRequests[Player.UserId]
		if not GiftDetails then
			warn("[ProductSystemServer] ProcessDevProductReciept: Method called on developer product that IsDevProductGift but no entry from player is present in PendingDevProductGiftRequests.")
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		Details = GiftDetails
		
		local GiftInfoPacket = {
			type = "gift_beacon",
			product_id = GiftDetails.DevProductId,
			product_type = "developer_product",
			targetplayer_id = GiftDetails.GiftingToId,
			from_id = RecieptInfo.PlayerId,
			server_id = game.JobId or game.PrivateServerId,
			message = GiftDetails.Message,
			
			gift_id = HTTPService:GenerateGUID(),
		}
		SendGiftBeacon(GiftInfoPacket)
		
		print("[ProductServiceServer] Gift sent:", GiftInfoPacket)
		Rep.Events.ProductService.SuccessfulPurchase:FireClient(Player, RecieptInfo.ProductId, true, GiftDetails)
		
	else -- Regular developer product purchase for the player themselves
		print("Started dev product purchase self logic")
		local Success, Error = RunDeveloperProductCallback(Player, RecieptInfo.ProductId, false)
		if Success then
			print("purchase dev product for self success")
			Rep.Events.ProductService.SuccessfulPurchase:FireClient(Player, RecieptInfo.ProductId, false)
		else
			if RunDeveloperProductCallback(Player, RecieptInfo.ProductId, false) == false then
				warn("dev product callback error")
				Rep.Events.ProductService.PurchaseServerError:FireClient(Player)
			end
		end
	end
	
	local PurchaseType = "DeveloperProduct"
	if ProductEntry.IsGiftProduct == true and ProductEntry.IsGamepassGift == true then
		PurchaseType = "Gamepass"
	end
	
	-- Log purchase on account
	LogPurchase(Player, RecieptInfo.CurrencySpent, {
		Type = PurchaseType,

		ProductId = RecieptInfo.ProductId,
		RobuxSpent = RecieptInfo.CurrencySpent,
		Timestamp = os.time(),
		IsGift = ProductEntry.IsGiftProduct,
		Message = (Details and Details.Message) or nil,
	})
	print("Logged purchase")
	
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

local function CheckProduct(Type, ProductId, GiftCheck)
	if Type == "Gamepass" then
		if not ProductInfo.Gamepasses[ProductId] then
			return false, "No such gamepass"
		end
		
		if GiftCheck then
			if not ProductInfo.Gamepasses[ProductId].IsGiftable then
				return false, "Gamepass is not giftable"
			end
		end
		
		return true
	elseif Type == "DeveloperProduct" then
		if not ProductInfo.DeveloperProducts[ProductId] then
			return false, "No such developer product"
		end
		
		if GiftCheck then
			if not ProductInfo.DeveloperProducts[ProductId].IsGiftProduct then
				return false, "Developer product is not giftable"
			end
		else
			if ProductInfo.DeveloperProducts[ProductId].IsGiftProduct then
				return false, "You can't purchase a gift for yourself"
			end
		end
		
		return true
	else
		return false, "Invalid product type"
	end
end


-- TODO Add request validation IMPORTANT: validate that the gamepassid is giftable and giftingtoid exists
function module.OnGiftPurchaseRequest(Player: Player, GiftType: string, ProductId: number, GiftingToId: number, Message: string?)
	if GiftType == nil or ProductId == nil or GiftingToId == nil then
		return false, "Invalid request"
	end
	--print(typeof(GiftType), typeof(ProductId), typeof(GiftingToId))
	
	local CheckTrue, CheckError = CheckProduct(GiftType, ProductId, true)
	if CheckTrue == false then
		return CheckTrue, CheckError
	end
	
	if GiftType == "Gamepass"  then
		if not module:OwnsProduct(GiftingToId, ProductId) then
			PendingGamepassGiftRequests[Player.UserId] = {
				GamepassId = ProductId,
				GiftingToId = GiftingToId,
				Message = Message or nil
			}
		else
			return false, "Player already owns gamepass"
		end
	
		MarketPlaceService:PromptProductPurchase(Player, ProductInfo.Gamepasses[ProductId].GiftDevProductId)
		
		
	elseif GiftType == "DeveloperProduct" then
		PendingDevProductGiftRequests[Player.UserId] = {
			DevProductId = ProductId,
			GiftingToId = GiftingToId,
			Message = Message or nil
		}
		
		MarketPlaceService:PromptProductPurchase(Player, ProductId)
	end
end

function module.PromptSelfPurchase(Player, Type, ProductId)
	if (Type ~= "Gamepass" and Type ~= "DeveloperProduct") or ProductId == nil then
		return false, "Invalid request"
	end
	
	local CheckTrue, CheckError = CheckProduct(Type, ProductId, false)
	if CheckTrue == false then
		return false, CheckError
	end
	
	if Type == "Gamepass" then
		
		if module:OwnsProduct(Player, ProductId) then
			return false, "You already own this gamepass"
		end
		MarketPlaceService:PromptGamePassPurchase(Player, ProductId)
		
	elseif Type == "DeveloperProduct" then
		MarketPlaceService:PromptProductPurchase(Player, ProductId)
	end
end

function module.OnGiftBeacon(InfoPacket)
	print("Recieved Gift Beacon")
	local TargetPlayer = Players:GetPlayerByUserId(InfoPacket.targetplayer_id)
	if not TargetPlayer then
		return
	end
	print("Beacon: Player is in server")
	
	-- Send a return beacon packet back to other server
	local ReturnInfoPacket = InfoPacket
	ReturnInfoPacket.type = "gift_beacon_return"
	
	MessagingService:SendInfoPacket(ReturnInfoPacket)
	
	if InfoPacket.product_type == "gamepass" then
		Cache[TargetPlayer.UserId].Ownership[InfoPacket.product_id] = true
		-- Player will get notified via RecievedGift event
	elseif InfoPacket.product_type == "developer_product" then
		RunDeveloperProductCallback(TargetPlayer, ProductInfo.DeveloperProducts[InfoPacket.product_id].GiftParent, true)
	end
	
	Rep.Events.ProductService.RecievedGift:FireClient(TargetPlayer, InfoPacket)
end

function module.OnReturnGiftBeacon(InfoPacket)
	local WaitingThread = WaitingGiftBeacons[InfoPacket.gift_id]
	if WaitingThread then
		task.cancel(WaitingThread)
		print("Received return beacon for", InfoPacket, " cancelling datastore add")
	end
end

function module.OnPlayerAdd(Player: Player)
	local PendingGifts, OwnershipData = CheckForPendingGifts(Player)
	Cache[Player.UserId] = OwnershipData

	Rep.Events.ProductService.OwnershipTableUpdate:FireClient(Player, OwnershipData)

	for i,v in ProductInfo.Gamepasses do
		--print(module:OwnsProduct(Player, i), i)
	end

	if #PendingGifts > 0 then
		print("Pending gifts for player", Player.Name, PendingGifts)

		repeat
			task.wait()
		until Player:GetAttribute("Loaded")

		for i,v in PendingGifts do
			if v.product_type == "developer_product" then
				--print("Gifted developer product in pending gifts, running callback")
				RunDeveloperProductCallback(Player, ProductInfo.DeveloperProducts[v.product_id].GiftParent, true)
			end

			Rep.Events.ProductService.RecievedGift:FireClient(Player, v, true)
		end

	end
end




Players.PlayerRemoving:Connect(function(Player: Player)
	-- Clean up to prevent memory leak
	Cache[Player.UserId] = nil
	
	if PendingGamepassGiftRequests[Player.UserId] then
		PendingGamepassGiftRequests[Player.UserId] = nil
	end
	
	if PendingDevProductGiftRequests[Player.UserId] then
		PendingDevProductGiftRequests[Player.UserId] = nil
	end
end)

MarketPlaceService.PromptGamePassPurchaseFinished:Connect(module.HandleGamepassPurchase)
MarketPlaceService.ProcessReceipt = module.ProcessDevProductReciept

Rep.Events.ProductService.GiftProductRequest.OnServerInvoke = module.OnGiftPurchaseRequest
Rep.Events.ProductService.SelfPurchaseRequest.OnServerInvoke = module.PromptSelfPurchase

Rep.Events.ProductService.GetOwnershipTable.OnServerInvoke = function(Player: Player)
	if Cache[Player.UserId] then
		return true, Cache[Player.UserId]
	else
		return false, "No cache entry"
	end
end

MessagingService:AttachInfoPacketListener("gift_beacon", module.OnGiftBeacon)
MessagingService:AttachInfoPacketListener("gift_beacon_return", module.OnReturnGiftBeacon)


return module
