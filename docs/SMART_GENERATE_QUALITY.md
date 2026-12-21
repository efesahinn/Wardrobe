# Smart Generate outfit quality

## Confirmed causes

The previous engine selected one outerwear item before scoring complete
outfits, so every cold-weather result reused it. Occasion scoring depended
mostly on a generic style label, letting the learned color compatibility score
put casual sneakers into Business outfits and hoodies above dress shirts in
Quick Swap. It had no cross-garment season check. The diversity pass considered
only exact item overlap among the first 160 scored combinations, which still
allowed nearly identical outfits.

The engine now uses category-aware occasion suitability, checks incompatible
seasonal structures, scores several outerwear options with each strong base
outfit, and reranks candidates by item, subtype, style and palette variety
within a quality band. It evaluates at most 300 base outfits with six outerwear
options after the initial base pass. Quick Swap uses the same contextual score.
If fewer than three combinations meet the quality band, it returns fewer
recommendations rather than filling with unsuitable outfits.
The bundled ML model and wardrobe data are unchanged.

## Same-catalog comparison

Both runs used the 88-item demo catalog, bundled model v1.0.0, Izmir at 10°C,
winter season, and identical benchmark code. Names below reflect actual ranked
results on the Windows development machine.

| Request | Previous engine | Updated engine |
| --- | --- | --- |
| Casual 1 | Blue Hoodie + Dark Blue Straight Jeans + Black Leather Sneakers + Blue Denim Jacket | Beige Sweatshirt + Beige Chinos + Beige Suede Sneakers + Beige Overshirt |
| Casual 2 | Blue Hoodie + Dark Blue Straight Jeans + Gray Canvas Sneakers + Blue Denim Jacket | Brown Hoodie + Brown Chinos + Brown Chelsea Boots + Brown Bomber Jacket |
| Casual 3 | Blue Hoodie + Dark Blue Straight Jeans + Gray Hiking Boots + Blue Denim Jacket | Blue Hoodie + Dark Blue Straight Jeans + Black Leather Sneakers + Blue Denim Jacket |
| Business 1 | Navy Oxford Shirt + Navy Chinos + Black Leather Sneakers + Navy Blazer | Navy Oxford Shirt + Navy Chinos + Brown Leather Loafers + Navy Blazer |
| Business 2 | Navy Knit Sweater + Navy Tailored Trousers + Black Leather Sneakers + Navy Blazer | Light Blue Oxford Shirt + Navy Tailored Trousers + Brown Chelsea Boots + Navy Coat |
| Business 3 | Navy Oxford Shirt + Navy Tailored Trousers + Black Leather Sneakers + Navy Blazer | Navy Knit Sweater + Navy Tailored Trousers + Black Dress Shoes + Navy Blazer |

For Quick Swap on Business outfit 1, the previous top five replacement tops
were Navy Knit Sweater, Blue Hoodie, Navy Oversized T-Shirt, Light Blue Oxford
Shirt and Black Cardigan. The updated order is Light Blue Oxford Shirt, Navy
Knit Sweater, White Dress Shirt, Black Dress Shirt and Cream Knit Sweater.
Same-category alternatives remain available below these top choices.

## Performance and limits

Five warm synchronous runs on the 88-item catalog took **[100, 100, 101,
103, 148] ms** with the previous engine (median **101 ms**) and **[198, 211,
217, 239, 256] ms** with the updated engine (median **217 ms**). The extra
work is bounded; these are desktop measurements, not Android device latency.
The benchmark excludes image loading, UI rendering and storage. On-device
latency and fashion quality with personal wardrobes still need review.
