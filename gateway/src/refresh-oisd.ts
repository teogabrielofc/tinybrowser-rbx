import { OisdList } from "./oisd";
const list = new OisdList({ refreshMs: 0 });
await list.init();
console.log(JSON.stringify(list.stats(), null, 2));
