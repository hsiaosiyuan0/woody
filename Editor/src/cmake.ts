import {StreamLanguage, type StringStream} from "@codemirror/language";
import {cmake} from "@codemirror/legacy-modes/mode/cmake";

type CMakeState = {continueString: boolean; bracketEnd: string | null; bracketStyle: string};

// Extend the existing mode with CMake's multiline bracket arguments/comments.
function bracketToken(stream: StringStream, state: CMakeState) {
  const delimiter = state.bracketEnd!;
  const end=stream.string.indexOf(delimiter,stream.pos),style=state.bracketStyle;
  if(end<0)stream.skipToEnd();
  else {stream.pos=end+delimiter.length;state.bracketEnd=null;}
  return style;
}
export const cmakeLanguage=StreamLanguage.define<CMakeState>({
  name: cmake.name,
  startState: (indentUnit: number)=>({...(cmake.startState!(indentUnit) as Pick<CMakeState, "continueString">),bracketEnd:null,bracketStyle:"string"}),
  token(stream, state) {
    if(state.bracketEnd)return bracketToken(stream,state);
    if(stream.eatSpace())return null;
    if(!state.continueString){
      const bracket=stream.match(/(#?)\[(=*)\[/);
      if(Array.isArray(bracket)){state.bracketEnd="]"+bracket[2]+"]";state.bracketStyle=bracket[1]?"comment":"string";return bracketToken(stream,state);}
    }
    if(stream.match(/\$(?:ENV|CACHE)?\{[^}]*\}/))return "variableName";
    const style=cmake.token(stream,state);
    return style==="def"?"variableName.function":style;
  },
  languageData: {commentTokens:{line:"#",block:{open:"#[[",close:"]]"}}}
});

export const cmakeCacheLanguage=StreamLanguage.define({
  name:"cmake-cache",
  startState: ()=>({part:"key"}),
  token(stream, state) {
    if(stream.sol())state.part="key";
    if(stream.eatSpace())return null;
    if(state.part==="key"){
      if(stream.match("//")||stream.eat("#")){stream.skipToEnd();return "comment";}
      if(stream.match(/^[^:=]+(?=:[^=]*=)/)){state.part="type";return "variableName";}
      stream.skipToEnd();return null;
    }
    if(stream.eat("=")){state.part="value";return "operator";}
    if(state.part==="type"){
      if(stream.eat(":"))return "operator";
      stream.eatWhile(ch=>ch!=="=");return "typeName";
    }
    stream.skipToEnd();
    const value=stream.current().trim();
    if(/^(ON|OFF|TRUE|FALSE|YES|NO)$/i.test(value))return "bool";
    if(/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(value))return "number";
    return "string";
  },
  languageData:{commentTokens:{line:"//"}}
});
