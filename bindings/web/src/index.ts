export { resolveWritingMode, type WritingMode } from './writingMode.ts';
export { Utf8Utf16Mapper } from './utf8Utf16Mapper.ts';
export {
  unpackLayoutSnapshot,
  unpackPageSlices,
  type MglLayoutGlyph,
  type MglLayoutLine,
  type MglLayoutResult,
  type MglLayoutRun,
  type MglPageSlice,
  type MglTextStyle,
} from './types.ts';
export {
  MglGlyphPathCache,
  drawVerticalLayout,
  type OutlineProvider,
} from './canvasRenderer.ts';
export {
  MglCanvasEditor,
  wordBoundaryAt,
  hitTestLayout,
  caretRectForOffset,
  selectionRectsForRange,
  drawVerticalSelectionAndCaret,
  type MglRect,
  type MglCanvasPaintState,
  type MglCanvasEditorOptions,
} from './editorController.ts';
