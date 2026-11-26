import {StreamLanguage} from "@codemirror/language";
import {json} from "@codemirror/legacy-modes/mode/javascript";

export const jsonLanguage = StreamLanguage.define({
  ...json,
  token(stream, state) {
    const style = json.token(stream, state);
    if (style === "string property") return "variableName";
    if (style === "atom") return stream.current() === "null" ? "null" : "bool";
    if (style === "operator" && stream.current() === "-") return "number";
    return style;
  }
});
