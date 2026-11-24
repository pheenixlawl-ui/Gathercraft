"""Independent offline W reference. Supply the accepted map sizes in cells (after HBD)."""
ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
DIRECTIONS = [(-1,-1),(0,-1),(1,-1),(-1,0),(1,0),(-1,1),(0,1),(1,1)]
COSTS = (100, 150, 200, 300)


def number(value, digits):
    return "".join(ALPHABET[value >> shift & 63] for shift in reversed(range(0, digits*6, 6)))


def integer(text):
    value = 0
    for char in text:
        value = value*64 + ALPHABET.index(char)
    return value


def dimensions(zone, maps):
    width, height = maps.get(zone, (0, 0))
    if not (0 < zone < 2**18 and 0 < width <= 1024 and 0 < height <= 1024):
        raise ValueError("map")
    return width, height


def decode(packet, maps):
    if not 10 <= len(packet) <= 250 or not packet.startswith("WA"):
        raise ValueError("W header")
    zone = integer(packet[2:5])
    width, height = dimensions(zone, maps)
    rows, count = {}, 0
    for chain in packet[5:].split("."):
        if len(chain) < 5:
            raise ValueError("short chain")
        start = integer(chain[:4])
        x, y = divmod(start >> 4, 1024)
        if start & 15 or x >= width or y >= height:
            raise ValueError("chain start")
        for symbol in chain[4:]:
            rank, bits = divmod(integer(symbol), 8)
            dx, dy = DIRECTIONS[rank]
            edge = x, y, rank
            x, y = x+dx, y+dy
            count += 1
            if count > 240 or not (0 <= x < width and 0 <= y < height):
                raise ValueError("step")
            cost, normal = rows.get(edge, (0, False))
            rows[edge] = max(cost, COSTS[bits//2]), normal or bits%2 == 0
    return zone, rows, count


def encode(zone, records, maps):
    """Records map (x,y,direction rank) to (raw cost, falls, ride count)."""
    width, height = dimensions(zone, maps)
    steps = {}
    for edge, (cost, falls, rides) in records.items():
        x,y,rank = edge
        if rank not in range(8) or not 100 <= cost <= 1023 or not 0 <= falls <= rides <= 255 or not rides:
            raise ValueError("own piece")
        dx,dy = DIRECTIONS[rank]
        if 0 <= x < width and 0 <= y < height and 0 <= x+dx < width and 0 <= y+dy < height:
            stage = sum(cost >= boundary for boundary in (125, 175, 250))
            steps[edge] = ALPHABET[rank*8 + stage*2 + int(falls == rides)]
    header = "WA" + number(zone, 3)
    packet, count, packets = header, 0, []
    for root in sorted(steps, key=lambda e: (e[1], e[0], e[2])):
        edge, continuing = root, False
        while edge in steps:
            x,y,rank = edge
            start = number((x*1024+y)*16, 4)
            prefix = "" if continuing else ("." if count else "") + start
            if count == 240 or len(packet)+len(prefix)+1 > 250:
                packets.append(packet)
                packet, count, prefix = header, 0, start
            packet += prefix + steps.pop(edge)
            count += 1
            dx,dy = DIRECTIONS[rank]
            edge = next(((x+dx,y+dy,r) for r in range(8) if (x+dx,y+dy,r) in steps), None)
            continuing = True
    if count:
        packets.append(packet)
    return packets


def sender_id(sender, realm=None):
    name, sep, source = sender.partition("-")
    def clean(text):
        return text.replace(" ", "").replace("'", "").translate(str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz"))
    name, source = clean(name), clean((source if sep else realm) or "")
    if not name or not source:
        raise ValueError("incomplete sender")
    value = 2166136261
    for byte in (name+"-"+source).encode("utf-8"):
        value = (value ^ byte)*16777619 & 0xffffffff
    return value & 0xffffff


if __name__ == "__main__":
    maps = {1434:(512,32)}
    sample = "WAAWaAoFAg"
    assert encode(1434, {(10,20,4):(100,0,1)}, maps) == [sample]
    assert decode(sample, maps) == (1434,{(10,20,4):(100, True)},1)
    for v in range(64):
        rank, stage, fall = v//8, (v//2)%4, v%2
        packet = sample[:-1]+ALPHABET[v]
        assert encode(1434,{(10,20,rank):(COSTS[stage],fall,1)},maps)==[packet]
        assert decode(packet,maps)[1]=={(10,20,rank):(COSTS[stage],not fall)}
    for bad in ("WBAWaAoFAg","WAAAAAoFAg","WAAWaAoFBg","WAAWaAAAAA",
                sample+".",sample+"..AoFAg",sample+"|","WAAWaAoFA"+"g"*241):
        try:
            decode(bad,maps)
        except ValueError:
            continue
        raise AssertionError(bad)
    assert decode(sample+".AoFAn",maps)[1:]==({(10,20,4):(300,True)},2)
    assert encode(1434,{(511,0,4):(100,0,1)},maps)==[]
    for name,realm,expected in (("Alice-Realm",None,7122873),("ALICE","Area 52",14074280),
            ("Aß-Un'goro",None,9132871),("Äna-éire",None,4179044),("Bób","Argent Dawn",14174761),
            ("Z"*120,"Realm",8668843)):
        assert sender_id(name,realm)==expected
    print("W reference: 64 symbols, fixed vectors, invalid packets and 6 sender IDs passed")
