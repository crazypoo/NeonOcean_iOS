#!/usr/bin/env python3
"""Generate a CI-only OpenStep project from the authoritative Xcode JSON project.

Do not commit a second project or independently maintain source membership.
Preserve target IDs used by the checked-in shared scheme. Unsupported JSON
features fail closed rather than silently dropping build inputs.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
from validate_target_membership import load_project, membership_errors

PHASES = {"compile-sources": "PBXSourcesBuildPhase", "resources": "PBXResourcesBuildPhase",
          "frameworks": "PBXFrameworksBuildPhase"}
TYPES = {".swift":"sourcecode.swift", ".json":"text.json", ".strings":"text.plist.strings",
         ".xcassets":"folder.assetcatalog", ".plist":"text.plist.xml", ".storyboard":"file.storyboard"}
PRODUCTS = {"application":"com.apple.product-type.application",
            "bundle.unit-test":"com.apple.product-type.bundle.unit-test"}

def require_fields(row, required, optional=()):
    if not isinstance(row, dict) or not set(required) <= set(row) <= set(required)|set(optional):
        raise ValueError("Unsupported JSON project fields: "+str(row.keys() if isinstance(row,dict) else row))

def serialize(value, depth=0):
    pad="\t"*depth
    if isinstance(value, dict):
        return "{\n"+"".join(pad+"\t"+serialize(k)+" = "+serialize(v,depth+1)+";\n"
                              for k,v in value.items())+pad+"}"
    if isinstance(value, list):
        return "(\n"+"".join(pad+"\t"+serialize(v,depth+1)+",\n" for v in value)+pad+")"
    if isinstance(value, str): return json.dumps(value, ensure_ascii=False)
    if type(value) is int: return str(value)
    raise ValueError("Unsupported OpenStep value")

def generate(project):
    require_fields(project,("default-configuration","configurations","localizations","packages",
        "files","targets","build-settings","last-upgrade","last-swift-update"))
    objects={}
    def add(kind, key, explicit=None, **attrs):
        ident=explicit or hashlib.sha256((kind+":"+key).encode()).hexdigest()[:24].upper()
        if not re.fullmatch(r"[A-Fa-f0-9]{24}",ident) or ident in objects:
            raise ValueError("Duplicate or invalid object ID: "+ident)
        objects[ident]={"isa":kind,**attrs}
        return ident
    names={t["name"]:t["id"] for t in project["targets"]}
    if len(names)!=len(project["targets"]): raise ValueError("Duplicate targets")
    members={}
    products={}
    def membership(ref, node):
        for target_phase in node.get("target-membership",[]):
            target,phase=target_phase.split("/")
            if target not in names or phase not in PHASES: raise ValueError("Unknown membership")
            members.setdefault((target,phase),[]).append(ref)
    def walk(nodes, prefix=""):
        result=[]
        for node in nodes:
            kind=node.get("kind","file")
            path=node.get("path",node.get("name"))
            key=prefix+"/"+path
            if kind=="group":
                require_fields(node,("kind","children"),("name","path"))
                attrs={"children":walk(node["children"],key),"sourceTree":"<group>"}
                for k in ("name","path"):
                    if k in node: attrs[k]=node[k]
                ref=add("PBXGroup",key,**attrs)
                if path=="Products" and not prefix: products["group"]=ref
            elif kind=="variant-group":
                require_fields(node,("kind","name","children","target-membership"))
                children=[]
                for child in node["children"]:
                    require_fields(child,("path",))
                    loc=child["path"].split("/",1)[0]
                    if not loc.endswith(".lproj"): raise ValueError("Invalid localization")
                    children.append(add("PBXFileReference",key+"/"+child["path"],
                        path=child["path"],name=loc[:-6],sourceTree="<group>",
                        lastKnownFileType=TYPES[Path(child["path"]).suffix]))
                ref=add("PBXVariantGroup",key,name=node["name"],children=children,sourceTree="<group>")
                membership(ref,node)
            elif kind=="file":
                require_fields(node,("path",),("target-membership","id","type","index"))
                if path.startswith("<PRODUCTS>/"):
                    filename=path.split("/",1)[1]
                    ref=add("PBXFileReference",key,node["id"],path=filename,
                        explicitFileType=node["type"],includeInIndex=int(node.get("index",False)),
                        sourceTree="BUILT_PRODUCTS_DIR")
                    products["Products/"+filename]=ref
                else:
                    ref=add("PBXFileReference",key,node.get("id"),path=path,
                        lastKnownFileType=node.get("type") or TYPES[Path(path).suffix],sourceTree="<group>")
                membership(ref,node)
            else: raise ValueError("Unsupported file kind: "+kind)
            result.append(ref)
        return result
    main=add("PBXGroup","root",children=walk(project["files"]),sourceTree="<group>")
    package_refs={}
    for package in project["packages"]:
        require_fields(package,("kind","repository","version"))
        require_fields(package["version"],("revision",))
        if package["kind"]!="remote": raise ValueError("Unsupported package kind")
        name=Path(package["repository"]).stem
        if name in package_refs: raise ValueError("Duplicate package")
        package_refs[name]=add("XCRemoteSwiftPackageReference",name,repositoryURL=package["repository"],
                               requirement={"kind":"revision","revision":package["version"]["revision"]})
    configurations=project["configurations"]
    def config_list(key, settings):
        ids=[]
        for config in configurations:
            values={}
            overrides={}
            for k,v in settings.items():
                match=re.fullmatch(r"([^\[]+)\[config=([^\]]+)\]",k)
                if match:
                    if match[2] not in configurations: raise ValueError("Unknown configuration")
                    if match[2]==config: overrides[match[1]]=v
                else: values[k]=v
            values.update(overrides)
            ids.append(add("XCBuildConfiguration",key+"/"+config,name=config,buildSettings=values))
        return add("XCConfigurationList",key,buildConfigurations=ids,
                   defaultConfigurationIsVisible=0,defaultConfigurationName=project["default-configuration"])
    project_id=hashlib.sha256(b"PBXProject:root").hexdigest()[:24].upper()
    attributes={"LastUpgradeCheck":"2630","LastSwiftUpdateCheck":"2630","BuildIndependentTargetsInParallel":"YES",
                "TargetAttributes":{}}
    for t in project["targets"]:
        require_fields(t,("name","id","product","product-type","build-phases","build-settings"),
                       ("package-product-members","dependencies","test-host-target"))
        name=t["name"]
        if set(t["build-phases"])!=set(PHASES): raise ValueError("Unexpected build phases")
        packages=[]
        package_build_files=[]
        for p in t.get("package-product-members",[]):
            require_fields(p,("package","product-name","build-phase"))
            if p["build-phase"]!={"build-phase":"frameworks"}: raise ValueError("Unsupported package phase")
            dep=add("XCSwiftPackageProductDependency",name+"/"+p["product-name"],
                    package=package_refs[p["package"]],productName=p["product-name"])
            packages.append(dep)
            package_build_files.append(add("PBXBuildFile",name+"/package/"+p["product-name"],productRef=dep))
        phases=[]
        for phase in t["build-phases"]:
            files=[add("PBXBuildFile",name+"/"+phase+"/"+ref,fileRef=ref)
                   for ref in members.get((name,phase),[])]
            if phase=="frameworks": files+=package_build_files
            phases.append(add(PHASES[phase],name+"/"+phase,buildActionMask=2147483647,
                              files=files,runOnlyForDeploymentPostprocessing=0))
        deps=[]
        for dependency in t.get("dependencies",[]):
            proxy=add("PBXContainerItemProxy",name+"/"+dependency,containerPortal=project_id,
                      proxyType=1,remoteGlobalIDString=names[dependency],remoteInfo=dependency)
            deps.append(add("PBXTargetDependency",name+"/"+dependency,target=names[dependency],targetProxy=proxy))
        attrs={}
        if "test-host-target" in t: attrs["TestTargetID"]=names[t["test-host-target"]]
        attributes["TargetAttributes"][t["id"]]=attrs
        add("PBXNativeTarget",name,t["id"],name=name,productName=name,productType=PRODUCTS[t["product-type"]],
            productReference=products[t["product"]],buildConfigurationList=config_list(name,t["build-settings"]),
            buildPhases=phases,buildRules=[],dependencies=deps,packageProductDependencies=packages)
    loc=project["localizations"]
    require_fields(loc,("development","supported"))
    add("PBXProject","root",project_id,attributes=attributes,
        buildConfigurationList=config_list("project",project["build-settings"]),
        compatibilityVersion="Xcode 14.0",developmentRegion=loc["development"],hasScannedForEncodings=0,
        knownRegions=sorted(set(loc["supported"])|{loc["development"]}),mainGroup=main,
        productRefGroup=products["group"],projectDirPath="",projectRoot="",
        packageReferences=list(package_refs.values()),targets=list(names.values()))
    return {"archiveVersion":1,"classes":{},"objectVersion":56,"objects":objects,"rootObject":project_id}

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--project",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    args=parser.parse_args()
    project=load_project(args.project)
    errors,count=membership_errors(project,args.project.resolve().parent.parent)
    if errors: raise ValueError("\n".join(errors))
    result=generate(project)
    # Refuse overwrite even if a caller supplies a tracked project by mistake.
    with args.output.open("x",encoding="utf-8") as out:
        out.write("// !$*UTF8*$!\n"+serialize(result)+"\n")
    print(f"Generated CI compatibility project: {count} Swift source files, {len(result['objects'])} objects")

if __name__=="__main__": main()
