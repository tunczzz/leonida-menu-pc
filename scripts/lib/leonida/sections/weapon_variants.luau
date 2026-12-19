--!strict
-- Leonida Menu (PC) - section "weapon": data for Weapon Menu > All weapons & variants (weap_all_variants).
-- Loaded the first time that page opens (never at menu start). Data only: no natives, nothing runs here.
--
-- Source: Kerosene (ACDevkit/Kerosene, MIT) src/weapons_catalog.inc, generated there by tools/re/gen_weapons.py
-- from the game's item catalog (catalog_sp.zmt) and text tables of GTA VI 1.0.2.1: every weapon item with its
-- catalog category, and every unique variant with the gun it belongs to. Regenerate with
-- tmp/weapon07/gen_variants.py.
--
-- Lines: "W|weapon hash|category|name" and, under a weapon, "V|variant part hash|kind|name|shop" where kind is
-- 0 shop exclusive, 1 story signature, 2 named (carried by a story person, gang or agency).

local D = {}

D.categories = { "Pistols", "Revolvers", "SMGs", "Assault Rifles", "Rifles", "Shotguns", "Sniper Rifles", "Machine Guns", "Launchers", "Special Guns", "Throwables", "Knives & Blades", "Bats, Clubs & Tools", "Sports & Toys", "Gadgets", "Story & NPC Versions", "Hidden & Unused" }

D.rows = [[
W|63701876|0|Duke 1922
V|0094BE96|0|The Silver 1922|Big Shots
V|5A297B68|2|Brainwasher 1922|
V|DA248785|2|Brian's 1922|
V|A8151FF9|2|Deadringer 1922|
V|017F9FED|2|Martha's 1922|
V|95CE7B6C|2|Money Bag 1922|
V|95587C52|2|Monty's 1922|
V|70C4D65D|2|Raul's 1922|
V|E60B1C1F|2|Russo's 1922|
W|29EB8AE0|0|Fairview Kalinga .50
V|9D09B5D0|2|Black Eagle Import Kalinga .50|
V|51D3A2E9|2|Convict Kalinga .50|
V|64572C77|2|Gil's Kalinga .50|
W|362C337E|0|Girardi ES9
V|026F10C5|0|Sand Storm ES9|Big Shots
V|599A84FE|1|Duval Signature ES9|
V|F823D5F4|2|Quarter Mile ES9|
W|B46F4EFE|0|Girardi ES18
V|AB657CD9|2|The Guardian ES18|
W|5875B5DC|0|Klose K17
V|64C5A615|0|Nite Raptor K17|Black Eagle
V|818F19BC|1|Caminos Signature K17|
V|520E3438|2|DWNPLY's K17|
V|4E1CCD51|2|EJ's K17|
V|97E22C2F|2|PTT Youngin$ K17|
V|C8DB537A|2|San4San K17|
W|58A6DAA2|0|Klose K17 MCD
V|9E7557A0|2|Dumpster K17 MCD|
V|0EB9AEDE|2|Stoner K17 MCD|
W|9FCAD864|0|Schlamm DRX
V|20F85842|0|Rogue Alpha DRX|Quickscope
V|FA45F3CF|2|The Patriarch DRX|
W|A0F6D6A7|0|Scorpio Nipper .38
V|3A6BBCFC|0|Mahi Nipper .38|Chuck's Tackle & Shot
V|B1AC303B|2|Assassin Nipper .38|
V|F71DD6DE|2|Low Point Nipper .38|
V|E467D276|2|Turnt Nipper .38|
V|4B76ED28|2|Zodiac Nipper .38|
W|63900E61|1|Duke Mustang .357
V|1FFF4D15|0|Honky Tonk Mustang .357|Phil's Ammu-Nation
V|56D31B70|2|Couch Potato Mustang .357|
W|B0942FB7|1|Hawk & Little .38
V|E7A27CDF|0|Jack Sheepe H&L .38|Biff's Gun Supply
V|24708D4A|2|Cargo H&L .38|
V|D6587A06|2|Donnie's H&L .38|
V|B45B016E|2|Lyle's H&L .38|
V|DD6A1FB3|2|Ride Free H&L .38|
W|796A1F2A|1|Hawk & Little Morgan
W|A96D4140|1|Scorpio Akulus
V|CFE4614A|2|Kingfishers Akulus|
V|4B9FC780|2|Swamp Bait Akulus|
W|40C2BFB8|1|Wortham WCR1
V|3761EB13|0|Iron & Oak WCR1|Iron & Oak
W|78F78BAD|2|AdB PD-90
W|5EA6E528|2|BZI Vatra
V|0A9F3C6B|0|Spangled Vatra|Jackson Firearms
V|7AC01354|2|Chronic Vatra|
V|C40F3EC4|2|Double Cross Vatra|
V|2734929A|2|Kolt & Associates Vatra|
W|3B209582|2|Deever Tech DSG
V|21C5830F|0|Pocketblast DSG|Griffin Shooting Range
V|0BFAB262|2|Eris Fresh DSG|
W|42A2194A|2|Schlamm DW-9
V|53371ED1|0|Dazzler DW-9|Iron & Oak
V|879291FC|2|Furry DW-9|
W|9B877501|2|Vom Feuer VF5
V|9DA186B7|2|Crabshack VF5|
V|6856D78E|2|Guardia Brothers VF5|
V|E0FB4976|2|Midlife Crisis VF5|
W|EDDA1BF8|2|Vom Feuer VF5C
V|E2E00556|2|Scrapper VF5C|
W|241C85A2|2|Wortham W-10
V|7334A196|0|Moneymaker W-10|Tequesta Guns & Ammo
V|9B775A81|2|Bae-Luxe's W-10|
V|38065D83|2|Chromium W-10|
V|555E2464|2|Little Friend W-10|
V|71500633|2|Roxy's W-10|
V|71CE2F14|2|Tyrone's W-10|
W|817F229B|2|Zhang Wu Type 9
V|4C727943|0|Neon Sunset Type 9|Vice City Firearms
V|F7D3F9B2|2|Conspiracist Type 9|
V|FFB3151D|2|Marabunta Grande Type 9|
W|D20C3144|3|AdB FRA
V|E2D331AF|2|Guardia Brothers FRA|
W|298D4E30|3|Duke 556
V|5F754AA1|0|Star Spangled 556|Phil's Ammu-Nation
V|2F1C94E7|2|Clunker 556|
V|D127A8DF|2|Cockroach Xtreme 556|
V|62DD0D81|2|Cold War 556|
V|00E292B5|2|GRX 556|
V|60DAF863|2|Kolt & Associates 556|
V|2D4B3165|2|Raul's CQB 556|
V|8AF6ECB7|2|Raul's Heist 556|
W|1CDD313E|3|Hillinger Heathen
V|1CDB2CBB|0|Vice City Heathen|Prestige Firearms
V|4CD636AC|2|Kingpin Heathen|
W|01B42DD9|3|Kozlov Hind
V|DAE3171D|0|Little Cuba Hind|Martez Empeños
W|5DD5E66D|3|Kozlov KZ-59
V|619A96E0|0|Nightmare KZ-59|Rodgers Ranch
V|EC0BDC6A|2|Drug Mule KZ-59|
V|C487DB86|2|La Polilla Negra KZ-59|
V|6FF3DB61|2|Marabunta Grande KZ-59|
V|2C65966E|2|Pete's KZ-59|
V|E4E24E72|2|San4San KZ-59|
W|B371B958|3|Vom Feuer VF-G1
V|9F65ABB0|2|La Polilla Negra VF-G1|
W|E685E32F|4|Hawk & Little Mediator
V|0616263A|0|Mossy Mediator|Barrage Gun Supply
W|ACBF3E81|4|Hillinger M306
W|CF339C0D|4|Hillinger M306 TMR
V|D6856F41|2|Black Eagle Import M306 TMR|
W|77080F3E|4|Wortham W-14
V|6980D289|0|Shack Attack W-14|Richardson Hunting Supplies
V|5E50E4E2|2|Copperheads W-14|
W|5694B416|4|Wortham W-22
V|0CB1AC53|2|Kingfishers W-22|
V|DBCADD80|2|Redneck W-22|
W|73C0E6BD|5|Fortune & Son Gorse 425
V|6DBBEA37|0|Basher Gorse 425|Pawn & Gun in Port Gellhorn
V|1EAC0CE3|2|San4San Gorse 425|
V|F1652289|2|Smuggler Gorse 425|
W|F238661C|5|Fortune & Son Moreland 850
V|FC3C459D|0|Watcher Pro Moreland 850|Tactical Outlet Guns
V|A9D4522F|2|CPD Moreland 850|
V|A0BB0FA6|2|Gutterball Moreland 850|
W|2E40179C|5|Girardi AZ1200
V|FE7650AC|0|Nitepower AZ1200|Black Eagle
W|A4C51AAE|5|Girardi Super400
V|4024A027|0|Bruiser Super400|Vice City Gun & Pawn
V|0D6F81AE|2|Hostile Super400|
W|218CBD7D|5|Girardi Verro
V|92AC39DC|2|Throttler Verro|
W|8A47693C|5|Goodwin Comshot 12
V|EC552A26|2|Hellspawn Comshot 12|
V|A634A68B|2|Unpacked Comshot 12|
W|62315124|5|Kozlov KVGA-12
V|79E5735B|2|Final Chapter KVGA-12|
W|6EE185AC|5|Mason & Keen Longshot
V|D93F5080|0|Woodhatch Longshot|Woodhatch
W|DD26FA33|5|Mason & Keen Shortstraw
V|E6E3A4E2|2|Final Chapter Shortstraw|
W|3A7F4DE1|5|Shrewsbury Drifter
V|80CDCB78|0|Darknite Drifter|Gellhorn Outfitters
V|11A1B24A|2|Dirty Drifter|
W|F6A49C8C|5|Shrewsbury Hobo
V|8BE3AA44|0|Backdoor Hobo|Zenon's Pawn Shop
V|D7979F08|2|Marabunta Grande Hobo|
W|F6F083A9|6|Fairview FF-50
V|811509A3|2|Island Poacher FF-50|
W|2F824957|6|Fairview FF-SR
V|E96513DC|2|Internal Affairs FF-SR|
W|13A8DC79|6|Fortune & Son Laird 350
V|0369E5C7|0|Fincredible Laird 350|Guns Aplenty
V|50B817D4|2|Hunter's Laird 350|
V|639CA278|2|Kingfishers Laird 350|
V|9D587F85|2|Mister Mangrove Laird 350|
V|B042CA80|2|Twin's Laird 350|
W|3DB03763|6|Shrewsbury SM-69
V|1D0118BB|0|Firebreak SM-69|Rusty Willis Jr. Hunting Supplies
V|D1F59B29|2|Cruel Huntsman's SM-69|
V|73196453|2|FIB SM-69|
V|F2ABAE5D|2|Killtelligence SM-69|
W|C4E9D4ED|6|Shrewsbury SMS-01
V|9BA43839|2|Gun Nut SMS-01|
V|F80BFC1E|2|IAA SMS-01|
W|D1882243|7|AdB M350
W|F2FB85F4|7|Goodwin LMG 6
V|9C1BF672|2|Francisco's LMG 6|
V|0DCC553C|2|Mercenary LMG 6|
W|7115D13A|8|Deever Tech GLR40
W|1FEF3CBD|8|Hauners H-AT
W|9A605B86|8|Hillinger Boomer
W|9C7767FE|9|Arras Bullhead
W|CECD88AB|9|Arras Flasher
W|F591E1D5|9|Coil Shocker
W|82ACE2D4|10|Flash Grenade
W|C24E18BF|10|Frag Grenade
W|517AB3F0|10|Molotov
W|25EAE03C|10|Sticky Bomb
W|8D6185FC|11|Bushcraft Knife
V|B8C92E0F|2|Cursed Knife|
V|50F88A6E|2|Donnie's Knife|
V|83C4ECC5|2|Tallaloko Knife|
W|98E79C22|11|Chef's Knife
W|D5B28DE0|11|Cleaver
W|4969611C|11|Combat Knife
V|6E8770BA|2|Soldier's Combat Knife|
W|EC26DA4A|11|Diving Knife
V|02679E44|2|Explorer's Knife|
V|8D73E454|2|Shark Knife|
W|BB98E9A9|11|EDC Knife
W|1F1A340C|11|Fillet Knife
W|6B992EEE|11|Hunting Knife
W|ED6E6008|11|Machete
W|A17B7528|11|Survival Knife
W|3DEF9F33|11|Switchblade
W|8A545EC9|11|Vegetable Knife
W|A856495A|12|Aluminum Bat
V|65761B58|2|Bae-Luxe's Bat|
V|DB02C2BC|2|Buntosaurus Bat|
W|29E48687|12|Baseball Bat
V|6267136C|2|Candy Suxxx Bat|
W|304358ED|12|Baton
W|E9578D10|12|Brass Knuckles
W|3BB4EDF6|12|Claw Hammer
W|573FE73A|12|Claw Hammer #2
W|F59F9D17|12|Claw Hammer #3
W|92B24A47|12|Club Hammer
W|D39BACD9|12|Crowbar
W|72E7B75C|12|Mallet
W|2EDAFB4B|12|Pipe
W|2ADA4BA0|12|Pipe Wrench
W|DC972F17|12|Pipe Wrench #2
W|25DCBACC|12|Pool Cue
W|FB1F3128|12|Shovel
W|57DF654F|12|Shovel #2
W|CD41EFD4|12|Shovel #3
W|027DF103|12|Sledgehammer
W|44B3E022|12|Spade
W|C64CC482|12|Torque Wrench
W|535741A4|12|Wrench
W|6531E559|12|Wrench #2
W|665A20B5|13|Basketball
W|B77A8708|13|Easter Egg
W|300AEA9F|13|Football
W|0208AC5F|13|Golf Club (Driver)
W|2B14D923|13|Golf Club (Iron)
W|74FBF8D2|13|Golf Club (Mini Putter)
W|1D1EABBB|13|Golf Club (Putter)
W|6D3C24F6|13|Golf Club (Wedge)
W|9BFBEA47|13|Mini Football
W|7B806ACE|13|Tennis Racket
W|C35C9BF1|13|Volleyball
W|48281305|13|Wheee Disc
W|9B1C613C|14|Binoculars
W|A120AF7B|14|Binoculars #2
W|A6023444|14|Camera
W|CCCA787D|14|Fishing Rod
W|EBA4BBDE|14|Flashlight
W|A2FB1CAE|14|Gas Can
W|D17E2826|14|Metal Detector
W|A13BCF8E|15|Assault Rifle (Story Version)
W|5DDF8E20|15|Hauners H-AT (Story Version)
W|7F0243FE|15|Pistol (Story Version)
W|E33BF980|15|Shotgun (Story Version)
W|117C38E9|16|Unarmed Variant 1
W|36570765|16|Unarmed Variant 2
W|49D27B05|16|Unarmed Variant 3
W|51F46B13|16|Unarmed Variant 4
W|7CE5574E|16|Unarmed Variant 5
W|AA9A07A0|16|Unarmed Variant 6
W|CA18897A|16|Unarmed Variant 7
W|D09C7B82|16|Unarmed Variant 8
W|E55C5763|16|Unarmed Variant 9
W|E7A06CE9|16|Unarmed Variant 10
W|ED1CDFF9|16|Unarmed Variant 11
W|F0C8AEDA|16|Unarmed Variant 12
W|7834603F|16|Unnamed Throwable
]]

return D
