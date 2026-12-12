# ProductService
ProductService is a Roblox module which handles Robux purchases and has functionality to gift gamepasses and developer products in real-time to other players through datastores and MessagingService. It also keeps track of gamepass ownership and can revoke gifts. Client and Server is included.
Everything including UI is included out of the box, you just have to add your own product IDs.

# Usage
### **Client:**
require the ProductClient module under the Client folder.

**ProductClient:GiftPlayerSelectorWithInfo(ProductId: number, ProductName: string, Price: number)**
  Prompt UI with player and message selector. When player presses send, ProductClient:GiftProductRequest will be called
  If purchase goes through, a popup will automatically show up on the client

**ProductClient:OwnsProduct(ProductId: number): boolean**
  Check if player owns specified gamepass either via their own purchase or via a gift

**ProductClient:GiftProductRequest(GiftType: string, ProductId: number, GiftingToId: number, GiftMessage: string?)**
  Wrapper for GiftProductRequest RemoteFunction that verifies request validity
  If purchase goes through, a popup will automatically show up on the client
  GiftType: "Gamepass" or "DeveloperProduct"

**ProductClient:BuyProductRequest(Type: string, ProductId: number)**
  Wrapper for SelfPurchaseRequest RemoteFunction that verifies request validity
  If purchase goes through, a popup will automatically show up on the client
  Type: "Gamepass" or "DeveloperProduct"
### **Server:**
**ProductServer:OwnsProduct(Player: Player | number, ProductId: number): boolean**
  Check if specified player owns specified gamepass either via their own purchase or via a gift

# ProductInfo and DevProductCallback format

### **ProductInfo module:**
This contains info for the products (gamepassees and developer products) in your game
```
local module = {
	-- GamepassId = {
	--    Name: Gamepass Name
	--    IsGiftable: If the gameepass can be gifted
	--    GiftDevProductId?: The ID of the developer product that is used to gift the gamepass
	-- }
	
	Gamepasses = {
		-- Example:
		[1476655845] = {
			Name = "1.5x Coins",
			IsGiftable = true,
			GiftDevProductId = 3408107646,
		},
	},


	DeveloperProducts = {
		-- GAMEPASS GIFT PRODUCTS
		-- 1.5x Coins gift
		[3408107646] = {
			Name = "[GIFT] 1.5x Coins", -- Name of product
			IsGiftProduct = true, -- is this a gift?
			IsGamepassGift = true, -- is this a gift that gives a gamepass?
			GiftParent = 1476655845, -- gamepass id that this gift gives
		},
		
		
		-- DEVELOPER PRODUCTS
		-- Knife developer product
		[3453764353] = {
			Name = "Knife", -- Name of product
			IsGiftable = true, -- is this a giftable developer product?
			IsGiftProduct = false, -- is this a gift?
			GiftDevProductId = 3453765075, -- ID of the developer product that needs to be purchased to gift this developer product
		},
		-- ^^ GIFT FOR Knife
		[3453765075] ={
			Name = "[GIFT] Knife",
			GiftParent = 3453764353,
			IsGiftProduct = true,
			IsGamepassGift = false,
		},
	}
}

return module
```

### **DevProductCallbacks module (under ProductServiceServer):**
These callbacks will be run to give the player their rewards from Developer Products
```
local module = {
  -- Example (this will be ran when developer product purchase goes through or when the player claims their gift. Target player will always be in the server when this runs.)
	[DevProductId] = function(Player: Player, ProductId: number, IsAGift: boolean)
      -- Function here
		  print("Developer Product purchased!")
	end,
}

return module
```

### Dependencies:
# GlobalMessagingServer (proprietary, will be published at some point)
# ProfileService + ReplicaService
