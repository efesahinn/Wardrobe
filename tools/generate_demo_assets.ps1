# Original product illustrations for the non-commercial SE380 demo wardrobe.
# Uses only Windows System.Drawing; the generated PNGs are bundled and portable.
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$assetRoot = Join-Path $root 'assets\demo_wardrobe'
$catalogPath = Join-Path $assetRoot 'demo_items.json'
$catalog = @(Get-Content -LiteralPath $catalogPath -Raw | ConvertFrom-Json)
$catalog = @($catalog | Where-Object {
  $_.id -notmatch '^demo_(2[1-9]|[3-8][0-9]|9[01])$'
})
$specs = @'
Navy Oxford Shirt|tops|Oxford Shirt|Navy|Business|allSeasons
Light Blue Oxford Shirt|tops|Oxford Shirt|Blue|Business|allSeasons
Black Polo Shirt|tops|Polo Shirt|Black|Casual|summer
White Polo Shirt|tops|Polo Shirt|White|Casual|summer
Beige Linen Shirt|tops|Linen Shirt|Beige|Casual|summer
Green Basic T-Shirt|tops|T-Shirt|Green|Casual|summer
Red Basic T-Shirt|tops|T-Shirt|Red|Casual|summer
Navy Oversized T-Shirt|tops|Oversized T-Shirt|Navy|Street|summer
Gray Oversized T-Shirt|tops|Oversized T-Shirt|Gray|Street|summer
Brown Hoodie|tops|Hoodie|Brown|Casual|winter
Blue Hoodie|tops|Hoodie|Blue|Street|winter
Beige Sweatshirt|tops|Sweatshirt|Beige|Casual|autumn
Purple Sweatshirt|tops|Sweatshirt|Purple|Casual|autumn
Navy Knit Sweater|tops|Knit Sweater|Navy|Business|winter
Cream Knit Sweater|tops|Knit Sweater|Beige|Casual|winter
Black Cardigan|tops|Cardigan|Black|Business|autumn
White Tank Top|tops|Tank Top|White|Sport|summer
Blue Athletic Top|tops|Athletic T-Shirt|Blue|Sport|summer
Gray Athletic Top|tops|Athletic T-Shirt|Gray|Sport|allSeasons
Pink Casual Shirt|tops|Casual Shirt|Pink|Casual|spring
Black Dress Shirt|tops|Dress Shirt|Black|Formal|allSeasons
White Dress Shirt|tops|Dress Shirt|White|Formal|allSeasons
Dark Blue Straight Jeans|bottoms|Straight Jeans|Blue|Casual|allSeasons
Light Blue Straight Jeans|bottoms|Straight Jeans|Blue|Casual|spring
Black Wide-Leg Jeans|bottoms|Wide-Leg Jeans|Black|Street|allSeasons
Gray Wide-Leg Jeans|bottoms|Wide-Leg Jeans|Gray|Street|allSeasons
Olive Chinos|bottoms|Chinos|Green|Business|allSeasons
Navy Chinos|bottoms|Chinos|Navy|Business|allSeasons
Brown Chinos|bottoms|Chinos|Brown|Casual|autumn
Black Tailored Trousers|bottoms|Tailored Trousers|Black|Formal|allSeasons
Gray Tailored Trousers|bottoms|Tailored Trousers|Gray|Business|allSeasons
Navy Tailored Trousers|bottoms|Tailored Trousers|Navy|Business|allSeasons
Black Joggers|bottoms|Joggers|Black|Sport|allSeasons
Green Joggers|bottoms|Joggers|Green|Sport|autumn
Blue Athletic Shorts|bottoms|Athletic Shorts|Blue|Sport|summer
Beige Linen Shorts|bottoms|Linen Shorts|Beige|Casual|summer
White Cotton Shorts|bottoms|Cotton Shorts|White|Casual|summer
Brown Corduroy Trousers|bottoms|Corduroy Trousers|Brown|Vintage|winter
Gray Sweatpants|bottoms|Sweatpants|Gray|Sport|winter
Blue Denim Jacket|outerwear|Denim Jacket|Blue|Casual|spring
Black Denim Jacket|outerwear|Denim Jacket|Black|Street|autumn
Brown Bomber Jacket|outerwear|Bomber Jacket|Brown|Casual|autumn
Green Bomber Jacket|outerwear|Bomber Jacket|Green|Street|autumn
Navy Overshirt|outerwear|Overshirt|Navy|Casual|spring
Beige Overshirt|outerwear|Overshirt|Beige|Casual|autumn
Gray Wool Coat|outerwear|Wool Coat|Gray|Formal|winter
Brown Wool Coat|outerwear|Wool Coat|Brown|Business|winter
Green Puffer Jacket|outerwear|Puffer Jacket|Green|Outdoor|winter
Blue Puffer Jacket|outerwear|Puffer Jacket|Blue|Outdoor|winter
White Lightweight Jacket|outerwear|Lightweight Jacket|White|Sport|spring
Black Lightweight Jacket|outerwear|Lightweight Jacket|Black|Casual|spring
Navy Blazer|outerwear|Blazer|Navy|Business|allSeasons
Black Blazer|outerwear|Blazer|Black|Formal|allSeasons
Gray Canvas Sneakers|shoes|Canvas Sneakers|Gray|Casual|spring
Navy Canvas Sneakers|shoes|Canvas Sneakers|Navy|Casual|summer
Black Leather Sneakers|shoes|Leather Sneakers|Black|Street|allSeasons
Beige Suede Sneakers|shoes|Suede Sneakers|Beige|Casual|spring
Blue Running Shoes|shoes|Running Shoes|Blue|Sport|allSeasons
Green Running Shoes|shoes|Running Shoes|Green|Sport|allSeasons
Brown Leather Loafers|shoes|Leather Loafers|Brown|Business|allSeasons
Black Leather Loafers|shoes|Leather Loafers|Black|Formal|allSeasons
Brown Chelsea Boots|shoes|Chelsea Boots|Brown|Business|winter
Gray Hiking Boots|shoes|Hiking Boots|Gray|Outdoor|winter
Black Dress Shoes|shoes|Dress Shoes|Black|Formal|allSeasons
Brown Dress Shoes|shoes|Dress Shoes|Brown|Formal|allSeasons
Brown Leather Belt|accessories|Leather Belt|Brown|Business|allSeasons
Black Leather Belt|accessories|Leather Belt|Black|Formal|allSeasons
Gold Wristwatch|accessories|Wristwatch|Yellow|Formal|allSeasons
Blue Sunglasses|accessories|Sunglasses|Blue|Casual|summer
Beige Canvas Tote|accessories|Canvas Tote Bag|Beige|Casual|allSeasons
Black Crossbody Bag|accessories|Crossbody Bag|Black|Street|allSeasons
'@ -split "`n" | Where-Object { $_.Trim() }
if ($specs.Count -ne 71) { throw "Expected 71 new items, got $($specs.Count)." }
$colors = @{
  Navy='#273C56'; Blue='#5079A6'; Black='#292A2E'; White='#EFEDE8'; Beige='#C9AF87';
  Green='#647958'; Red='#A84A4B'; Gray='#909096'; Brown='#795A45'; Purple='#76627F';
  Pink='#C78E9A'; Yellow='#B69857'
}
function Pt([int]$x,[int]$y) { New-Object System.Drawing.Point($x,$y) }
function Poly($g,$brush,$pen,[System.Drawing.Point[]]$points) {
  $g.FillPolygon($brush,$points)
  $g.DrawPolygon($pen,$points)
}
for ($i=0; $i -lt $specs.Count; $i++) {
  $parts = $specs[$i].Trim().Split('|')
  $number = $i + 21
  $slug = ($parts[0].ToLower() -replace '[^a-z0-9]+','_').Trim('_')
  $fileName = ('{0:D2}_{1}.png' -f $number,$slug)
  $id = ('demo_{0:D2}' -f $number)
  $entry = [ordered]@{id=$id;name=$parts[0];category=$parts[1];subcategory=$parts[2];color=$parts[3];style=$parts[4];season=$parts[5];image=$fileName}
  $catalog += [pscustomobject]$entry
  $bitmap = New-Object System.Drawing.Bitmap(280,320)
  $g = [System.Drawing.Graphics]::FromImage($bitmap)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.Clear([System.Drawing.Color]::White)
  $base = [System.Drawing.ColorTranslator]::FromHtml($colors[$parts[3]])
  if ($parts[0] -match '^(Light|Cream) ') {
    $base = [System.Drawing.Color]::FromArgb(255,[Math]::Min(255,$base.R+24),[Math]::Min(255,$base.G+24),[Math]::Min(255,$base.B+24))
  } elseif ($parts[0] -match '^(Dark|Olive) ') {
    $base = [System.Drawing.Color]::FromArgb(255,[Math]::Max(0,$base.R-24),[Math]::Max(0,$base.G-24),[Math]::Max(0,$base.B-24))
  }
  $dark = [System.Drawing.Color]::FromArgb(255,[Math]::Max(0,$base.R-36),[Math]::Max(0,$base.G-36),[Math]::Max(0,$base.B-36))
  $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Rectangle(35,25,210,265)),$base,$dark,90)
  $outline = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(95,40,40,40),1.5)
  $detail = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(125,255,255,255),2)
  $shadow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(24,0,0,0))
  $g.FillEllipse($shadow,55,286,170,13)
  switch ($parts[1]) {
    'tops' {
      $isTank = $parts[2] -match 'Tank'
      if ($isTank) {
        Poly $g $brush $outline @((Pt 102 49),(Pt 122 43),(Pt 158 43),(Pt 178 49),(Pt 183 265),(Pt 97 265))
      } else {
        Poly $g $brush $outline @((Pt 91 61),(Pt 117 44),(Pt 163 44),(Pt 189 61),(Pt 233 113),(Pt 212 145),(Pt 183 124),(Pt 181 263),(Pt 99 263),(Pt 97 124),(Pt 68 145),(Pt 47 113))
      }
      $g.DrawArc($outline,119,38,42,26,0,180)
      if ($parts[2] -match 'Shirt|Polo|Cardigan') {
        Poly $g $shadow $outline @((Pt 117 46),(Pt 140 72),(Pt 128 82),(Pt 108 55))
        Poly $g $shadow $outline @((Pt 163 46),(Pt 140 72),(Pt 152 82),(Pt 172 55))
        if ($parts[2] -match 'Shirt|Cardigan') {
          $g.DrawLine($detail,140,75,140,254)
          foreach ($y in @(94,124,154,184,214)) { $g.FillEllipse([System.Drawing.Brushes]::White,138,$y,4,4) }
        }
      }
      if ($parts[2] -match 'Hoodie') { $g.DrawArc($detail,105,17,70,65,180,180); $g.DrawLine($detail,130,73,126,115); $g.DrawLine($detail,150,73,154,115) }
      if ($parts[2] -match 'Sweater|Sweatshirt') { $g.DrawLine($detail,102,248,178,248) }
      if ($parts[2] -match 'Athletic|Oversized') { $g.DrawLine($detail,103,189,177,189) }
      if ($parts[2] -match 'Oxford') { $g.DrawRectangle($detail,153,102,18,17) }
      if ($parts[2] -match 'Polo') { $g.DrawLine($detail,140,76,140,109) }
      if ($parts[2] -match 'Cardigan') { $g.DrawLine($detail,104,89,104,242) }
      if ($parts[2] -match 'Dress Shirt') { $g.DrawLine($detail,75,132,94,132); $g.DrawLine($detail,186,132,205,132) }
    }
    'bottoms' {
      $shorts = $parts[2] -match 'Shorts'
      $hem = if ($shorts) { 180 } else { 277 }
      $width = if ($parts[2] -match 'Wide-Leg') { 114 } else { 124 }
      Poly $g $brush $outline @((Pt 87 44),(Pt 193 44),(Pt 200 98),(Pt 187 $hem),(Pt $width $hem),(Pt 140 124),(Pt (280-$width) $hem),(Pt 93 $hem),(Pt 80 98))
      $g.DrawLine($detail,88,62,192,62)
      $g.DrawLine($detail,140,67,140,120)
      $g.DrawLine($detail,95,91,125,103)
      $g.DrawLine($detail,185,91,155,103)
      if ($parts[2] -match 'Joggers|Sweatpants') { $g.DrawLine($detail,95,$hem,122,$hem); $g.DrawLine($detail,158,$hem,185,$hem) }
      if ($parts[2] -match 'Tailored') { $g.DrawLine($detail,110,111,109,$hem); $g.DrawLine($detail,170,111,171,$hem) }
      if ($parts[2] -match 'Corduroy') { foreach ($x in @(104,113,166,175)) { $g.DrawLine($detail,$x,108,$x,260) } }
    }
    'outerwear' {
      $hem = if ($parts[2] -match 'Coat|Puffer') { 278 } else { 247 }
      Poly $g $brush $outline @((Pt 92 48),(Pt 119 36),(Pt 161 36),(Pt 188 48),(Pt 230 91),(Pt 211 143),(Pt 185 121),(Pt 184 $hem),(Pt 96 $hem),(Pt 95 121),(Pt 69 143),(Pt 50 91))
      $g.DrawLine($detail,140,46,140,$hem)
      $g.DrawLine($detail,106,152,125,163)
      $g.DrawLine($detail,174,152,155,163)
      if ($parts[2] -match 'Puffer') { foreach ($y in @(86,121,157,193,229)) { $g.DrawLine($detail,97,$y,183,$y) } }
      if ($parts[2] -match 'Blazer|Coat|Overshirt') {
        Poly $g $shadow $outline @((Pt 118 40),(Pt 141 93),(Pt 127 105),(Pt 104 55))
        Poly $g $shadow $outline @((Pt 162 40),(Pt 139 93),(Pt 153 105),(Pt 176 55))
      }
      if ($parts[2] -match 'Denim') { $g.DrawLine($detail,100,118,121,139); $g.DrawLine($detail,180,118,159,139) }
      if ($parts[2] -match 'Blazer') { $g.FillEllipse([System.Drawing.Brushes]::White,139,150,4,4); $g.FillEllipse([System.Drawing.Brushes]::White,139,182,4,4) }
      if ($parts[2] -match 'Lightweight') { $g.DrawLine($detail,99,225,181,225) }
    }
    'shoes' {
      foreach ($offset in @(0,66)) {
        Poly $g $brush $outline @((Pt (33+$offset) 170),(Pt (52+$offset) 143),(Pt (95+$offset) 150),(Pt (117+$offset) 180),(Pt (139+$offset) 192),(Pt (145+$offset) 214),(Pt (33+$offset) 214))
        $g.FillRectangle([System.Drawing.Brushes]::White,34+$offset,211,110,9)
        $g.DrawRectangle($outline,34+$offset,211,110,9)
        if ($parts[2] -match 'Boots') { $g.FillRectangle($brush,51+$offset,105,44,64); $g.DrawRectangle($outline,51+$offset,105,44,64) }
        if ($parts[2] -match 'Sneakers|Running') { foreach ($y in @(165,174,183)) { $g.DrawLine($detail,72+$offset,$y,101+$offset,$y) } }
        if ($parts[2] -match 'Dress Shoes') { $g.DrawLine($detail,65+$offset,178,105+$offset,178); $g.DrawLine($detail,69+$offset,185,103+$offset,185) }
        if ($parts[2] -match 'Loafers') { $g.DrawArc($detail,63+$offset,157,45,28,0,180) }
      }
    }
    'accessories' {
      if ($parts[2] -match 'Belt') { $g.FillRectangle($brush,27,146,226,30); $g.DrawRectangle($outline,27,146,226,30); $g.DrawRectangle($detail,126,143,33,36) }
      elseif ($parts[2] -match 'Watch') { $g.FillRectangle($brush,119,48,42,220); $g.DrawEllipse($outline,96,113,88,88); $g.FillEllipse([System.Drawing.Brushes]::White,104,121,72,72); $g.DrawLine($outline,140,157,140,132); $g.DrawLine($outline,140,157,160,170) }
      elseif ($parts[2] -match 'Sunglasses') { $g.DrawArc((New-Object System.Drawing.Pen($base,10)),43,130,83,50,0,180); $g.DrawArc((New-Object System.Drawing.Pen($base,10)),154,130,83,50,0,180); $g.DrawLine($outline,124,147,156,147) }
      else { $g.FillRectangle($brush,62,116,156,129); $g.DrawRectangle($outline,62,116,156,129); $g.DrawArc($outline,102,63,76,100,180,180); $g.DrawLine($detail,80,164,200,164) }
    }
  }
  # Small garment seams make each original illustration distinct while keeping
  # the catalog's neutral product-card treatment.
  $mark = $i % 11
  switch ($parts[1]) {
    'tops' { $g.DrawLine($detail,108,210+$mark*3,119,210+$mark*3) }
    'bottoms' { $g.DrawLine($detail,97,122+$mark*5,106,122+$mark*5) }
    'outerwear' { $g.DrawLine($detail,159,204+$mark*3,171,204+$mark*3) }
    'shoes' { $g.DrawLine($detail,53+$mark*2,195,63+$mark*2,195) }
    'accessories' { $g.DrawLine($detail,80+$mark*7,174,89+$mark*7,174) }
  }
  $g.Dispose()
  $bitmap.Save((Join-Path $assetRoot $fileName),[System.Drawing.Imaging.ImageFormat]::Png)
  $bitmap.Dispose(); $brush.Dispose(); $outline.Dispose(); $detail.Dispose(); $shadow.Dispose()
}
$catalog | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $catalogPath -Encoding UTF8
Write-Host "Generated $($specs.Count) original PNG illustrations; catalog contains $($catalog.Count) items."
