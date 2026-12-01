---
id: weather
name: Weather
summary: Current weather and forecasts for any place, no key needed (Open-Meteo).
commands:
  weather: Give me the current weather and a short forecast for {args}, using the weather command. If no place is given, use where I am from memory, or ask.
---

# Weather
JSON output:

    weather "Berlin"
    weather "Tbilisi" --days 7

Prefer this over web search for weather questions; pair it with a widget for a nice forecast card.

## Setup

```bash setup
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/weather" <<'HARNESS_PLUGIN_HELPER'
#!/usr/bin/env python3
import argparse, json, sys, urllib.parse, urllib.request
parser = argparse.ArgumentParser(prog="weather")
parser.add_argument("place")
parser.add_argument("--days", type=int, default=3)
args = parser.parse_args()
def get(url):
    return json.load(urllib.request.urlopen(url, timeout=20))
found = get("https://geocoding-api.open-meteo.com/v1/search?count=1&name=" + urllib.parse.quote(args.place)).get("results")
if not found:
    sys.exit("no place called %s" % args.place)
place = found[0]
query = {"latitude": place["latitude"], "longitude": place["longitude"], "timezone": "auto", "forecast_days": max(1, min(args.days, 16)), "current": "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m", "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"}
data = get("https://api.open-meteo.com/v1/forecast?" + urllib.parse.urlencode(query))
codes = {0: "clear", 1: "mostly clear", 2: "partly cloudy", 3: "overcast", 45: "fog", 48: "fog", 51: "drizzle", 53: "drizzle", 55: "drizzle", 61: "light rain", 63: "rain", 65: "heavy rain", 71: "light snow", 73: "snow", 75: "heavy snow", 80: "showers", 81: "showers", 82: "heavy showers", 95: "thunderstorm", 96: "thunderstorm with hail", 99: "thunderstorm with hail"}
daily = data["daily"]
print(json.dumps({"place": ", ".join(x for x in [place.get("name"), place.get("country")] if x), "units": data.get("current_units", {}), "now": dict(data["current"], sky=codes.get(data["current"]["weather_code"], "")), "days": [{"date": daily["time"][i], "sky": codes.get(daily["weather_code"][i], ""), "min": daily["temperature_2m_min"][i], "max": daily["temperature_2m_max"][i], "rain_chance": daily["precipitation_probability_max"][i], "sunrise": daily["sunrise"][i][-5:], "sunset": daily["sunset"][i][-5:]} for i in range(len(daily["time"]))]}, ensure_ascii=False, indent=1))
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/weather"
```
