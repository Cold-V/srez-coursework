"""Fetch the official CBR daily quote for the publication date."""
from datetime import datetime
from decimal import Decimal, InvalidOperation
from xml.etree import ElementTree

from live_feeds import FeedError, download

CBR_API = "https://www.cbr.ru/scripts/XML_daily.asp"


def daily_quotes(day):
    try:
        root = ElementTree.fromstring(download(CBR_API, {"date_req": day.strftime("%d/%m/%Y")}, "application/xml, text/xml"))
        effective = datetime.strptime(root.attrib["Date"], "%d.%m.%Y").date()
        if root.tag != "ValCurs" or effective > day:
            raise ValueError("некорректная дата котировки")
        result = {}
        for item in root.findall("Valute"):
            value = Decimal(item.findtext("Value", "").replace(",", "."))
            nominal = int(item.findtext("Nominal", ""))
            code = item.findtext("CharCode")
            if code and value.is_finite() and value > 0 and nominal > 0:
                result[code] = {"fx_value": str(value), "fx_nominal": nominal, "fx_date": effective.isoformat()}
        return result
    except (ElementTree.ParseError, KeyError, ValueError, InvalidOperation) as exc:
        raise FeedError("Банк России вернул некорректные котировки") from exc
