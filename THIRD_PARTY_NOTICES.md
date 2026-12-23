# Third-party notices

StatDeck: GPL-3.0 (see LICENSE). © 2026 Macloving, a Space Cherries LLC product.

## Code

- MaclovingKit 1.0.0, MIT, https://github.com/maclovingapp-org/macloving-kit
- Sparkle, MIT, https://github.com/sparkle-project/Sparkle (through MaclovingKit)

Everything else uses Apple system frameworks and the system `libsqlite3`.

## Data sources

| Source | License / terms | How StatDeck uses it |
|---|---|---|
| **Open-Meteo** (open-meteo.com) | Weather data under CC BY 4.0. The free API is for non-commercial use; commercial distribution needs an Open-Meteo subscription. | Forecasts. Attribution is shown next to every forecast. |
| **GeoNames**, via Open-Meteo geocoding | CC BY 4.0 | Place search |
| **U.S. National Weather Service** (api.weather.gov) | Public domain | Severe-weather alerts for U.S. places. Requests identify StatDeck in their User-Agent header, as NWS asks. |
| **ipify** (api.ipify.org) | Free public service | Public IP lookup, only when you turn it on |

## Algorithms

The solar and lunar positions are StatDeck's own implementation, based on published algorithms:

- Jean Meeus, *Astronomical Algorithms* (2nd ed.)
- the NOAA solar calculation method
