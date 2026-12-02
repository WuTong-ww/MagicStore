"""Isolated public Web build. Never edits source imports or copies local secrets."""
import argparse,hashlib,html,json,os,re,shutil,subprocess,time
from pathlib import Path
from fontTools import subset
from fontTools.ttLib import TTFont
from pck_audit import SERVER_ONLY_DATA, audit_public
import web_audio
import web_cover
import web_opening_music
import web_pack_music
from web_pack_split import split_public_pack
from web_engine_template import select_template

ROOT=Path(__file__).resolve().parents[1]
RUNTIME=('assets','data','scenes','scripts','themes','shaders','web')
COPY_KEYS={'title','loading','local','storage','storage_preview','progress','retry','failure','canvas','note_title','open','lighting','opening',
           'fullscreen_enter','fullscreen_exit','fullscreen_hint','fullscreen_fallback',
           'fullscreen_landscape_enter','fullscreen_landscape_offer','fullscreen_landscape_wait',
           'fullscreen_rotation_hint','fullscreen_exit_rotation'}
DEPLOYMENTS=('github','modelscope')
VARIANT_USER_DIR={'preview':'MagicStorePreviewR3','main':'ZeroHourStore','modelscope_ai':'MagicStoreModelScopeAI'}
MODELSCOPE_BRIDGE='modelscope-dialogue.js'

def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()


def expose_save_sync(path):
    """Expose the completion of a real IDBFS pass on the pinned engine template."""
    source = path.read_text(encoding='utf8')
    anchor = 'Module["initFS"]=GodotFS.init;'
    if source.count(anchor) != 1:
        raise RuntimeError("Pinned Web template has no single IDBFS initialization hook")
    bridge = """
const magicStoreOriginalSync = GodotFS.sync;
let magicStoreSyncInFlight = null;
GodotFS.sync = function () {
    if (!magicStoreSyncInFlight) {
        magicStoreSyncInFlight = magicStoreOriginalSync().finally(() => {
            magicStoreSyncInFlight = null;
        });
    }
    return magicStoreSyncInFlight;
};
Module["magicStoreFlushUserFS"] = function (progressFile) {
    if (progressFile) {
        // Commit the changed primary in one write transaction. A full IDBFS
        // pass scans unrelated files and yields once per cursor entry.
        return new Promise((resolve) => {
            const root = GodotFS._mount_points[0];
            IDBFS.getDB(root, (error, db) => {
                if (error) { resolve(error); return; }
                const tx = db.transaction([IDBFS.DB_STORE_NAME], "readwrite");
                tx.oncomplete = () => resolve(null);
                tx.onabort = () => resolve(tx.error || new Error("Save transaction aborted"));
                const store = tx.objectStore(IDBFS.DB_STORE_NAME);
                for (const path of [root + "/saves", root + "/" + progressFile]) {
                    IDBFS.loadLocalEntry(path, (entryError, entry) => {
                        if (entryError) { tx.abort(); return; }
                        store.put(entry, path);
                    });
                }
                // Commit after the queued puts without waiting for their main-thread events.
                if (typeof tx.commit === "function") tx.commit();
            });
        });
    }
    // An already-running pass may have taken its snapshot before the new write.
    return magicStoreSyncInFlight
        ? magicStoreSyncInFlight.then(() => GodotFS.sync())
        : GodotFS.sync();
};
"""
    path.write_text(source.replace(anchor, anchor + bridge), encoding='utf8')
def copy_valid(raw):
    return (type(raw) is dict and set(raw)=={'version','copy'} and type(raw['version']) is int and raw['version']==1
            and type(raw['copy']) is dict and set(raw['copy'])==COPY_KEYS
            and all(type(s) is str and s.strip() and len(s)<300 for s in raw['copy'].values()))

def loading_note_pages():
    source = json.loads((ROOT / "data/story/notes.json").read_text(encoding="utf8"))
    pages = source.get("pages")
    if source.get("version") != 1 or type(pages) is not dict or len(pages) != 4:
        raise ValueError("The loading notebook requires four story pages")
    ordered = []
    for number in range(1, 5):
        page = pages.get(f"note_{number}")
        if (type(page) is not dict or type(page.get("page_number")) is not int or
                page["page_number"] != number or
                any(type(page.get(field)) is not str or not page[field].strip() for field in ("title", "text"))):
            raise ValueError(f"Invalid story note page {number}")
        ordered.append(page)
    return ordered

def render_loading_notes():
    pages = []
    for page in loading_note_pages():
        number = page["page_number"]
        state = "is-current" if number == 1 else ""
        hidden = "" if number == 1 else ' aria-hidden="true"'
        title = html.escape(page["title"])
        paragraphs = "".join(f"<p>{html.escape(text)}</p>" for text in page["text"].split("\n\n"))
        pages.append(f'<div class="note-page {state}" data-note-page="{number}"{hidden}>'
                     f'<h2>{title}</h2>{paragraphs}</div>')
    return "\n          ".join(pages)

def render_loading_shell(template, copy, variant, deployment):
    assert copy_valid(copy)
    if deployment not in DEPLOYMENTS:
        raise ValueError(f"Unknown Web deployment: {deployment}")
    values = copy['copy'].copy()
    preview_storage = values.pop('storage_preview')
    if variant == 'preview' and deployment == 'github':
        values['storage'] = preview_storage
    shell = web_cover.shell_values(template, variant)
    shell = shell.replace('$R3_FAILURE_JSON', json.dumps(values['failure'], ensure_ascii=True))
    for key in sorted(values, key=len, reverse=True):
        shell = shell.replace('$R3_'+key.upper(), html.escape(values[key]))
    return shell.replace("$R3_NOTE_PAGES", render_loading_notes())

def variant_settings(variant):
    user_dir=VARIANT_USER_DIR[variant]
    # Keep the production root mount so its previous saves remain visible.
    mounts=['/userfs'] if variant=='main' else ['/userfs/'+user_dir]
    features=['public_web']
    if variant=='modelscope_ai':
        features.append('modelscope_ai')
    return user_dir,mounts,features
def render_shell(variant,copy,mounts,deployment='github'):
    shell = render_loading_shell((ROOT/'web/shell.html').read_text(encoding='utf8'),copy,variant,deployment)
    if variant=='modelscope_ai':
        engine_script='<script src="$GODOT_URL"></script>'
        assert shell.count(engine_script)==1
        shell=shell.replace(engine_script,'<script src="'+MODELSCOPE_BRIDGE+'"></script>\n  '+engine_script)
    return shell.replace('$R3_PERSISTENT_PATHS',json.dumps(mounts))

def export_loading_font(copy,output):
    assert copy_valid(copy)
    font=TTFont(str(ROOT/'assets/fonts/LXGWWenKai-Regular.ttf'))
    font.recalcTimestamp=False
    options=subset.Options(); options.flavor='woff2'; options.name_IDs=['*']; options.name_legacy=True
    subsetter=subset.Subsetter(options=options)
    loading_text = "".join(copy["copy"].values()) + web_cover.load_config()["copy"]["note_next"]
    loading_text += "".join(page["title"] + page["text"] for page in loading_note_pages())
    subsetter.populate(text=loading_text, unicodes=range(32,127))
    subsetter.subset(font)
    names={1:'Midnight Loading',3:'MidnightLoading-Regular-1',4:'Midnight Loading',6:'MidnightLoading',16:'Midnight Loading',25:'MidnightLoading'}
    for record in font['name'].names:
        if record.nameID in names: record.string=names[record.nameID].encode(record.getEncoding(),errors='replace')
    font.flavor='woff2'; font.save(str(output)); font.close()
def references(root):
    found = set()

    def visit(value):
        if isinstance(value, str) and value.startswith('res://'):
            found.add(value[6:])
        elif isinstance(value, dict):
            for child in value.values():
                visit(child)
        elif isinstance(value, list):
            for child in value:
                visit(child)

    for path in (root / 'data').rglob('*.json'):
        relative = path.relative_to(root).as_posix()
        if (relative.startswith(('data/art/', 'data/build/'))
                or relative == 'data/web_audio_build.json' or relative in SERVER_ONLY_DATA):
            continue
        value = json.loads(path.read_text(encoding='utf8'))
        if relative == 'data/shop/visuals.json':
            # The item renderer reads the selected atlas or individual sprites.
            # The references and original sources are used by offline art QA.
            value.pop('original_sources', None)
            for item in value['items'].values():
                item.pop('reference', None)
        elif relative == 'data/ui/item_visuals.json':
            # These are lookup candidates for the editor-only comparison gallery.
            value.pop('legacy_atlas_paths', None)
            value.pop('legacy_reference_paths', None)
        visit(value)

    text_paths = [root / 'project.godot']
    for dirname in ('scripts', 'scenes', 'themes', 'shaders'):
        text_paths.extend(path for path in (root / dirname).rglob('*')
                          if path.suffix in ('.gd', '.tres', '.tscn', '.gdshader')
                          and 'dev' not in path.relative_to(root).parts)
    for path in text_paths:
        found.update(re.findall(r'res://([^"\s\'\)]+)', path.read_text(encoding='utf8')))
    return found
TEXTURE_SUFFIXES = {'.png', '.webp', '.svg', '.jpg', '.jpeg'}
DEVELOPMENT_DATA = {'assets/ART_ASSET_MANIFEST.json', 'assets/oracle/rws/provenance.json',
                    'data/web_audio_build.json', 'data/shop/economic_validation.json'}


def excluded(path, optimized, refs, music):
    name = path.as_posix()
    if any(p.startswith('.') for p in path.parts) or path.suffix in ('.key','.pem','.env','.cfg'):
        return True
    if (name.startswith(('assets/_incoming/', 'assets/cover/', 'data/art/', 'data/build/',
                         'scripts/dev/', 'scenes/dev/', 'web/icons/'))
            or name in DEVELOPMENT_DATA or name in SERVER_ONLY_DATA):
        return True
    if name.startswith('assets/audio/music/'):
        original = name.removesuffix('.import')
        return not music or isinstance(music, set) and original not in music
    if optimized and name.startswith('assets/'):
        if name == 'assets/fonts/NotoSansSC.ttf':
            return True
        if name.startswith('assets/_legacy/') or path.suffix.lower() in TEXTURE_SUFFIXES:
            return name not in refs
    return False


def write_runtime_check(path, stage, refs):
    # Pass a source inventory to the test instead of discovering it in the pack,
    # so an export filter that silently drops a whole directory still fails.
    scene_paths = {file.relative_to(stage).as_posix() for file in (stage / 'scenes').rglob('*.tscn')}
    data_paths = {file.relative_to(stage).as_posix() for file in (stage / 'data').rglob('*.json')}
    optional = {'assets/ui/title_calligraphy.png', 'assets/fonts/NotoSansSC.ttf'}
    texture_paths = {name for name in refs if name.startswith('assets/') and
                     Path(name).suffix.lower() in TEXTURE_SUFFIXES and name not in optional}
    path.write_text(json.dumps({'version': 1, 'scenes': sorted(scene_paths),
                                'data': sorted(data_paths), 'textures': sorted(texture_paths)}),
                    encoding='utf8')


def safe_reset(path):
    target=path.resolve(); expected=(ROOT/'.tools/r3-web/builds').resolve()
    assert target != expected and expected in target.parents, 'Build target must remain inside this task workspace'
    assert not target.exists(), 'Preserve previous build evidence; choose a new --attempt'
    target.mkdir(parents=True)
def run_engine(engine,stage,env,label,args,area):
    logfile=area/(label+'.log')
    started=time.monotonic()
    with logfile.open('w',encoding='utf8') as stream:
        code=subprocess.run([str(engine),'--headless','--path',str(stage)]+args,env=env,stdout=stream,stderr=subprocess.STDOUT).returncode
    errors=re.findall(r'^.*(?:SCRIPT ERROR:|ERROR:).*$',logfile.read_text(encoding='utf8',errors='replace'),re.M)
    result={'step':label,'exit_code':code,'seconds':round(time.monotonic()-started,3),'errors':errors,'log_sha256':sha(logfile)}
    print(json.dumps(result),flush=True)
    if code or errors: raise RuntimeError('Godot stage failed: '+label)
    return result
def hashed_modelscope_wasm(output):
    original = output / "index.wasm"
    filename = f"index-{sha(original)[:20]}.wasm"
    loader = output / "index.js"
    script = loader.read_text(encoding="utf-8")
    original_fetch = 'preloader.loadPromise(`${loadPath}.wasm`, size, true)'
    if script.count(original_fetch) != 1:
        raise ValueError("The Godot loader's WASM fetch changed")
    # Keep the official streaming path and index-based audio worklets.
    hashed_fetch = f'preloader.loadPromise({json.dumps(filename)}, size, true)'
    loader.write_text(script.replace(original_fetch, hashed_fetch), encoding="utf-8", newline="\n")
    original.rename(output / filename)
    return filename


def build(variant='preview',baseline=False,music=False,attempt='',fixture_music=False,deployment=None):
    if deployment is None:
        deployment = 'modelscope' if variant == 'modelscope_ai' else 'github'
    if deployment not in DEPLOYMENTS:
        raise ValueError(f"Unknown Web deployment: {deployment}")
    if fixture_music and (music or variant != 'preview' or baseline):
        raise ValueError("Fixture music is allowed only in a local optimized preview")
    with_music = music or fixture_music
    optimized_preview = variant == 'preview' and not baseline
    user_dir,mounts,features=variant_settings(variant)
    if with_music:
        features.append('withmusic')
    if optimized_preview:
        features.append('web_size_preview')
    mode = '-fixture-music' if fixture_music else '-music' if music else ''
    label=variant+('-baseline' if baseline else '-optimized')+mode
    if deployment != 'github':
        label+='-'+deployment
    if attempt:
        assert re.fullmatch('[a-z0-9-]+',attempt)
        label+='-'+attempt
    area=ROOT/'.tools/r3-web/builds'/label
    safe_reset(area)
    stage=area/'project'; output=area/'output'; stage.mkdir(); output.mkdir()
    refs=references(ROOT)
    music_paths=web_pack_music.music_sources(music,fixture_music)
    skipped=[]; copied=0
    for dirname in RUNTIME:
        for path in (ROOT/dirname).rglob('*'):
            if not path.is_file(): continue
            rel=path.relative_to(ROOT)
            if excluded(rel,not baseline,refs,music_paths):
                if path.suffix!='.import': skipped.append({'path':rel.as_posix(),'bytes':path.stat().st_size})
                continue
            # Never copy an import sidecar for an omitted original.
            if path.suffix=='.import' and excluded(Path(str(rel)[:-7]),not baseline,refs,music_paths): continue
            dest=stage/rel; dest.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(str(path),str(dest)); copied+=1
    if with_music and optimized_preview:
        web_pack_music.prepare_music(stage,area,music_paths,fixture_music)
    project=(ROOT/'project.godot').read_text(encoding='utf8')
    if not baseline:
        project=project.replace('[autoload]\n','[autoload]\n\nWebResourcePacks="*res://scripts/ui/web_resource_packs.gd"\n',1)
    project=re.sub(r'config/custom_user_dir_name="[^"]*"','config/custom_user_dir_name="'+user_dir+'"',project)
    if not baseline:
        project=project.replace('run/main_scene="res://scenes/main.tscn"','run/main_scene="res://scenes/web_startup.tscn"',1)
    (stage/'project.godot').write_text(project,encoding='utf8')
    opening_music = web_opening_music.build_opening_music(ROOT, stage, output, music_paths, user_dir)
    if deployment == 'modelscope' and not baseline:
        from web_core_font import stage_core_font
        stage_core_font(stage)
    compressed=[]
    if not baseline:
        for path in (stage/'assets').rglob('*.import'):
            if not path.name.endswith(('.png.import','.webp.import')):
                continue
            original = Path(str(path)[:-7]).relative_to(stage).as_posix()
            content = path.read_text(encoding='utf8')
            # Retain the existing Web treatment of past-life illustrations.
            if original.startswith('assets/past_lives/'):
                content = re.sub(r'compress/mode=\d+','compress/mode=1',content)
                content = re.sub(r'compress/lossy_quality=[0-9.]+','compress/lossy_quality=0.78',content)
                path.write_text(content,encoding='utf8')
            if re.search(r'(?m)^compress/mode=1$',content):
                compressed.append(original)
    copy=json.loads((ROOT/'web/copy.json').read_text(encoding='utf8')); assert copy_valid(copy)
    (stage/'web/shell.html').write_text(render_shell(variant,copy,mounts,deployment),encoding='utf8')
    template, template_info = select_template(ROOT, optimized_preview)
    preset='''[preset.0]
name="Web Public"
platform="Web"
runnable=true
advanced_options=false
dedicated_server=false
custom_features="%s"
export_filter="all_resources"
include_filter="data/*.json"
exclude_filter="web/*,assets/ART_ASSET_MANIFEST.json,*.env,*.key,*.pem"
export_path=""
script_export_mode=2
[preset.0.options]
custom_template/release="%s"
variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=false
vram_texture_compression/for_mobile=false
html/export_icon=false
html/custom_html_shell="res://web/shell.html"
html/canvas_resize_policy=0
html/focus_canvas_on_start=true
progressive_web_app/enabled=false
progressive_web_app/ensure_cross_origin_isolation_headers=false
''' % (','.join(features),template.as_posix())
    (stage/'export_presets.cfg').write_text(preset,encoding='utf8')
    env=os.environ.copy(); env.pop('SSLKEYLOGFILE',None)
    for name in ('APPDATA','LOCALAPPDATA','TEMP','TMP'):
        dest=area/'env'/name; dest.mkdir(parents=True,exist_ok=True); env[name]=str(dest)
    engine=ROOT/'.tools/godot/Godot_v4.6.3-stable_win64_console.exe'
    expected=json.loads((ROOT/'scripts/dev/toolchain.json').read_text())['version_output']
    assert subprocess.check_output([str(engine),'--version'],env=env).decode().strip()==expected
    stages=[run_engine(engine,stage,env,'import',['--import'],area)]
    if not baseline:
        stages.append(run_engine(engine,stage,env,'startup-cache',
                                 ['--script',str(ROOT/'tools/web_startup_cache.gd')],area))
    stages.append(run_engine(engine,stage,env,'export',['--export-release','Web Public',str(output/'index.html')],area))
    monolith=output/'index.pck'
    audit=audit_public(monolith,allow_music=with_music,music_sources=music_paths if with_music else None)
    (area/'package-audit.json').write_text(json.dumps(audit,indent=2)+'\n',encoding='utf8')
    if not baseline:
        pack_root=area/'pack-root'; pack_root.mkdir()
        pack_args=['--main-pack',str(output/'index.pck'),'--script',str(ROOT/'tests/export/r3_web_pack.gd')]
        smoke_features=[]
        if with_music:
            smoke_features.append('--expect-music')
        if variant=='modelscope_ai':
            smoke_features.append('--expect-modelscope-ai')
        if smoke_features:
            pack_args+=['--',*smoke_features]
        stages.append(run_engine(engine,pack_root,env,'pack-smoke',pack_args,area))
        runtime_inventory=area/'runtime-inventory.json'
        write_runtime_check(runtime_inventory,stage,refs)
        resource_args=['--main-pack',str(output/'index.pck'),'--script',
                       str(ROOT/'tests/web/runtime_resources.gd'),'--',str(runtime_inventory)]
        stages.append(run_engine(engine,pack_root,env,'runtime-resources',resource_args,area))
    packs = {} if baseline else split_public_pack(monolith, output, ROOT)
    expose_save_sync(output/'index.js')
    shell_output = output/'index.html'
    html_text = shell_output.read_text(encoding='utf8')
    wasm_name = hashed_modelscope_wasm(output) if deployment == 'modelscope' and not baseline else 'index.wasm'
    html_text = html_text.replace('$WEB_PACKS', json.dumps(packs)).replace('$WEB_WASM', wasm_name)
    html_text = html_text.replace('$WEB_CORE', packs.get('core', {}).get('file', 'index.pck'))
    if html_text.count('$WEB_OPENING_MUSIC') != 1:
        raise ValueError('Expected one Web music metadata placeholder in the export shell')
    html_text = html_text.replace('$WEB_OPENING_MUSIC', json.dumps(opening_music))
    shell_output.write_text(html_text, encoding='utf8')
    if packs:
        manifest = area/'deferred-packs.json'
        manifest.write_text(json.dumps(packs, indent=2), encoding='utf8')
        unpack_args = ['--main-pack', str(output/packs['core']['file']), '--script',
                       str(ROOT/'tests/web/deferred_packs.gd'), '--', str(output), str(manifest)]
        stages.append(run_engine(engine,pack_root,env,'deferred-packs',unpack_args,area))
        monolith.replace(area/'single-pack.pck')
    for script in ('wheel-focus.js', 'fullscreen.js', 'opening-music.js', 'boot.js'):
        shutil.copy2(ROOT/'web'/script, output/script)
    if variant=='modelscope_ai':
        shutil.copy2(ROOT/'web'/MODELSCOPE_BRIDGE,output/MODELSCOPE_BRIDGE)
    export_loading_font(copy,output/'loading.woff2')
    web_cover.copy_public_files(output)
    licenses=output/'licenses'; licenses.mkdir()
    for name in ('docs/GODOT-LICENSE.txt','docs/GODOT-COPYRIGHT.txt','docs/third-party.md','assets/fonts/LXGWWenKai-OFL.txt','assets/fonts/MidnightNumeric-OFL.txt','assets/fonts/ZhiMangXing-OFL.md','assets/fonts/LongCang-OFL.md','assets/audio/KENNEY-LICENSE.txt'):
        shutil.copy2(str(ROOT/name),str(licenses/Path(name).name))
    (output/'.nojekyll').write_text('',encoding='utf8')
    web_opening_music.verify_opening_music(output, opening_music)
    commit=subprocess.check_output(['git','rev-parse','HEAD'],cwd=str(ROOT)).decode().strip()
    files=[{'path':p.relative_to(output).as_posix(),'bytes':p.stat().st_size,'sha256':sha(p)} for p in sorted(output.rglob('*')) if p.is_file()]
    dirty=bool(subprocess.check_output(['git','status','--porcelain'],cwd=str(ROOT)).strip())
    info={'version':1,'commit':commit,'source_dirty':dirty,'engine':expected,'web_template':template_info,'threads':False,'variant':variant,'deployment':deployment,'music_included':with_music,'music_fixture':fixture_music,'packs':packs,'user_dir':user_dir,'persistent_paths':mounts,'files':files}
    info['opening_music'] = opening_music
    if music: info['music_provenance']=web_audio.proof()
    (output/'build-info.json').write_text(json.dumps(info,ensure_ascii=True,indent=2)+'\n',encoding='utf8')
    report={'variant':label,'source_commit':commit,'copied_files':copied,'excluded':skipped,'lossy_imports':compressed,'stages':stages,'web_template':template_info,'site_bytes':sum(p.stat().st_size for p in output.rglob('*') if p.is_file()),'files':files,'output':str(output),'music_included':with_music,'packs':packs,'font_source_sha256':sha(ROOT/'assets/fonts/LXGWWenKai-Regular.ttf')}
    report['opening_music'] = opening_music
    (area/'receipt.json').write_text(json.dumps(report,ensure_ascii=True,indent=2)+'\n',encoding='utf8')
    print(json.dumps({'output':str(output),'site_bytes':report['site_bytes'],'pck_bytes':audit['file_bytes'],'core_bytes':packs.get('core',{}).get('bytes',audit['file_bytes']),'lossy_imports':len(compressed),'excluded_files':len(skipped)}),flush=True)
    return report
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('--variant',choices=VARIANT_USER_DIR,default='preview'); parser.add_argument('--baseline',action='store_true'); parser.add_argument('--with-music',action='store_true'); parser.add_argument('--attempt',default='')
    parser.add_argument('--fixture-music',action='store_true')
    parser.add_argument('--deployment',choices=DEPLOYMENTS)
    args=parser.parse_args(); build(args.variant,args.baseline,args.with_music,args.attempt,args.fixture_music,args.deployment)
