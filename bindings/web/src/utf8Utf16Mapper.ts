/**
 * Bidirectional O(1) offset mapper between JS UTF-16 `string` indices and
 * Rust UTF-8 byte offsets, preserving supplementary-plane surrogate pairs.
 */
export class Utf8Utf16Mapper {
  readonly text: string;
  readonly utf16Length: number;
  readonly utf8Length: number;
  private readonly utf16ToUtf8Table: Uint32Array;
  private readonly utf8ToUtf16Table: Uint32Array;

  constructor(text: string) {
    this.text = text;
    this.utf16Length = text.length;

    let totalUtf8 = 0;
    for (const ch of text) {
      totalUtf8 += Utf8Utf16Mapper.utf8Len(ch.codePointAt(0)!);
    }
    this.utf8Length = totalUtf8;
    this.utf16ToUtf8Table = new Uint32Array(text.length + 1);
    this.utf8ToUtf16Table = new Uint32Array(totalUtf8 + 1);

    let u16 = 0;
    let u8 = 0;
    for (const ch of text) {
      const cp = ch.codePointAt(0)!;
      const cpU16 = ch.length;
      const cpU8 = Utf8Utf16Mapper.utf8Len(cp);
      for (let i = 0; i < cpU16; i++) this.utf16ToUtf8Table[u16 + i] = u8;
      for (let j = 0; j < cpU8; j++) this.utf8ToUtf16Table[u8 + j] = u16;
      u16 += cpU16;
      u8 += cpU8;
    }
    this.utf16ToUtf8Table[u16] = u8;
    this.utf8ToUtf16Table[u8] = u16;
  }

  private static utf8Len(cp: number): number {
    if (cp <= 0x7F) return 1;
    if (cp <= 0x7FF) return 2;
    if (cp <= 0xFFFF) return 3;
    return 4;
  }

  utf16ToUtf8(offset: number): number {
    if (offset <= 0) return 0;
    if (offset >= this.utf16Length) return this.utf8Length;
    return this.utf16ToUtf8Table[offset];
  }

  utf8ToUtf16(offset: number): number {
    if (offset <= 0) return 0;
    if (offset >= this.utf8Length) return this.utf16Length;
    return this.utf8ToUtf16Table[offset];
  }

  clampUtf16Boundary(offset: number): number {
    if (offset <= 0) return 0;
    if (offset >= this.utf16Length) return this.utf16Length;
    return this.utf8ToUtf16Table[this.utf16ToUtf8Table[offset]];
  }
}
