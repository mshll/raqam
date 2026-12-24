# Notice

Raqam. Copyright (C) 2026 Meshal.

Raqam is free software under the GNU Affero General Public License, version 3 ([LICENSE](LICENSE)).

Additional term under section 7(b) of that licence: every copy of Raqam, and every work based on it, must keep this notice, and an interactive work must show the line "Uses Raqam, copyright (C) 2026 Meshal" among its legal notices.

## Data

The tables in `Sources/Raqam/Resources/tables` (except `scalars.json`, `scales.json` and `spans.json`) and the `cities.json`, `countries.json` and `currencies.json` of each language are written by `Scripts/make-tables.py` from the sources below. The data has been selected, renamed and converted.

| Source | Used for | Licence |
|---|---|---|
| [GeoNames](https://www.geonames.org) | cities, countries, regions, time zones of places | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Unicode CLDR 49](https://cldr.unicode.org) | names of countries, cities, units and currencies, currency signs | Unicode License 3.0, below |
| [Wikidata](https://www.wikidata.org) | names of cities in each language | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| [OurAirports](https://ourairports.com/data/) | airports | public domain |
| [exchange-api](https://github.com/fawazahmed0/exchange-api) | stored exchange rates | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| [U.S. Bureau of Labor Statistics](https://www.bls.gov/cpi/), series CUUR0000SA0 | consumer prices | public domain |
| [USDA FoodData Central](https://fdc.nal.usda.gov), SR Legacy, April 2018 | densities of foods | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| [IANA Time Zone Database](https://www.iana.org/time-zones) | time zones | public domain |

Tax brackets were typed in from the pages of the tax authorities, which `Scripts/make-tables.py` names beside each country.

## GeoNames

Contains data from GeoNames (https://www.geonames.org), licensed under the Creative Commons Attribution 4.0 International License (https://creativecommons.org/licenses/by/4.0/). Changes were made. The data is provided "as is" without warranty or any representation of accuracy, timeliness or completeness.

## U.S. Department of Agriculture

U.S. Department of Agriculture, Agricultural Research Service. FoodData Central, SR Legacy, April 2018. https://fdc.nal.usda.gov

## U.S. Bureau of Labor Statistics

Consumer price index, series CUUR0000SA0, retrieved with the BLS API on 23 December 2026. BLS.gov cannot vouch for the data or analyses derived from these data after the data have been retrieved from BLS.gov.

## Unicode CLDR

```text
COPYRIGHT AND PERMISSION NOTICE

Copyright © 2001–2026 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
```
